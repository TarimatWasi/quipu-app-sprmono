package com.tarimatwasi.quipu.bff.infrastructure.adapter.in.rest.auth.controller;

import com.tarimatwasi.quipu.auth.application.port.in.NoActiveSessionException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyLoginException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Configuration;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Options;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Passkey;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Passkeys;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.SessionProof;
import com.tarimatwasi.quipu.bff.infrastructure.adapter.in.rest.auth.controller.AuthBffController.SessionResponse;
import com.tarimatwasi.quipu.shared.access.AccessSessions;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.Base64;
import java.util.UUID;
import org.jspecify.annotations.Nullable;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseCookie;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import org.springframework.web.bind.annotation.CookieValue;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

@RestController
public class PasskeyBffController {

  private static final String BROWSER_COOKIE = "__Secure-quipu-passkey";
  private static final Duration BROWSER_AGE = Duration.ofMinutes(5);
  private static final SecureRandom RANDOM = new SecureRandom();
  private static final int MAX_PASSWORD = 128;
  private static final int MAX_NAME = 80;
  private static final int MAX_PROOF_LENGTH = 32_768;
  private static final CacheControl NO_STORE = CacheControl.noStore();

  private final PasskeyUseCase passkeys;
  private final AuthBffController auth;
  private final JsonMapper json;

  public PasskeyBffController(PasskeyUseCase passkeys, AuthBffController auth, JsonMapper json) {
    this.passkeys = passkeys;
    this.auth = auth;
    this.json = json;
  }

  public record RegistrationRequest(
      @NotBlank @Size(max = MAX_PASSWORD) String currentPassword,
      @NotBlank @Size(max = MAX_NAME) @Pattern(regexp = "\\P{Cc}*") String name) {}

  public record PasswordRequest(@NotBlank @Size(max = MAX_PASSWORD) String currentPassword) {}

  public record VerificationRequest(@NotNull UUID ceremonyId, @NotNull JsonNode credential) {}

  public record CeremonyResponse(UUID ceremonyId, JsonNode publicKey) {}

  @GetMapping("/bff/auth/passkeys/config")
  public ResponseEntity<Configuration> configuration() {
    return ResponseEntity.ok().cacheControl(NO_STORE).body(passkeys.configuration());
  }

  @PostMapping("/bff/auth/passkeys/registration/options")
  public ResponseEntity<CeremonyResponse> registrationOptions(
      @Valid @RequestBody RegistrationRequest request,
      Authentication authentication,
      HttpServletRequest servlet) {
    passkeys.requireOrigin(servlet.getHeader(HttpHeaders.ORIGIN));
    Options options =
        passkeys.beginRegistration(
            sessionProof(authentication), request.currentPassword(), request.name());
    return ResponseEntity.ok().cacheControl(NO_STORE).body(response(options));
  }

  @PostMapping("/bff/auth/passkeys/registration/verify")
  public ResponseEntity<Passkey> verifyRegistration(
      @Valid @RequestBody VerificationRequest request,
      Authentication authentication,
      HttpServletRequest servlet) {
    passkeys.requireOrigin(servlet.getHeader(HttpHeaders.ORIGIN));
    Passkey registered =
        passkeys.finishRegistration(
            sessionProof(authentication), request.ceremonyId(), proof(request.credential()));
    return ResponseEntity.status(HttpStatus.CREATED).cacheControl(NO_STORE).body(registered);
  }

  @PostMapping("/bff/auth/passkeys/login/options")
  public ResponseEntity<CeremonyResponse> loginOptions(
      @CookieValue(name = BROWSER_COOKIE, required = false) @Nullable String browser,
      HttpServletRequest servlet) {
    passkeys.requireOrigin(servlet.getHeader(HttpHeaders.ORIGIN));
    String binding = browser != null && validBinding(browser) ? browser : newBinding();
    Options options = passkeys.beginLogin(binding);
    ResponseCookie cookie =
        ResponseCookie.from(BROWSER_COOKIE, binding)
            .secure(true)
            .httpOnly(true)
            .sameSite("Lax")
            .path("/bff/auth/passkeys/login")
            .maxAge(BROWSER_AGE)
            .build();
    return ResponseEntity.ok()
        .cacheControl(NO_STORE)
        .header(HttpHeaders.SET_COOKIE, cookie.toString())
        .body(response(options));
  }

  @PostMapping("/bff/auth/passkeys/login/verify")
  public ResponseEntity<SessionResponse> verifyLogin(
      @Valid @RequestBody VerificationRequest request,
      @CookieValue(name = BROWSER_COOKIE, required = false) @Nullable String browser,
      HttpServletRequest servlet,
      HttpServletResponse response) {
    passkeys.requireOrigin(servlet.getHeader(HttpHeaders.ORIGIN));
    if (browser == null || !validBinding(browser)) {
      throw new PasskeyLoginException();
    }
    var login = passkeys.finishLogin(browser, request.ceremonyId(), proof(request.credential()));
    return auth.startSession(login, servlet, response);
  }

  @GetMapping("/bff/auth/passkeys")
  public ResponseEntity<Passkeys> list(Authentication authentication) {
    return ResponseEntity.ok()
        .cacheControl(NO_STORE)
        .body(passkeys.list(sessionProof(authentication)));
  }

  @PostMapping("/bff/auth/passkeys/{id}/revoke")
  public ResponseEntity<Void> revoke(
      @PathVariable UUID id,
      @Valid @RequestBody PasswordRequest request,
      Authentication authentication,
      HttpServletRequest servlet) {
    passkeys.requireOrigin(servlet.getHeader(HttpHeaders.ORIGIN));
    passkeys.revoke(sessionProof(authentication), id, request.currentPassword());
    return ResponseEntity.noContent().cacheControl(NO_STORE).build();
  }

  @PostMapping("/bff/auth/passkeys/first-offer/decline")
  public ResponseEntity<Void> declineFirstOffer(
      Authentication authentication, HttpServletRequest servlet) {
    passkeys.requireOrigin(servlet.getHeader(HttpHeaders.ORIGIN));
    passkeys.declineFirstOffer(sessionProof(authentication));
    return ResponseEntity.noContent().cacheControl(NO_STORE).build();
  }

  private CeremonyResponse response(Options options) {
    return new CeremonyResponse(options.ceremonyId(), json.readTree(options.publicKey()));
  }

  private static String proof(JsonNode credential) {
    String proof = credential.toString();
    // Invalid proofs still reach the use case, so a matching challenge is always consumed.
    return credential.isObject() && proof.length() <= MAX_PROOF_LENGTH ? proof : "{}";
  }

  private static SessionProof sessionProof(Authentication authentication) {
    if (authentication instanceof JwtAuthenticationToken token
        && !AuthBffController.isTemporary(authentication)
        && token.getToken().getClaim(AccessSessions.SECURITY_VERSION_CLAIM)
            instanceof Number version) {
      try {
        return new SessionProof(
            Long.parseLong(authentication.getName()),
            AuthBffController.sessionIdOf(authentication),
            version.longValue());
      } catch (NumberFormatException e) {
        throw new NoActiveSessionException();
      }
    }
    throw new NoActiveSessionException();
  }

  private static boolean validBinding(String value) {
    return value.matches("[A-Za-z0-9_-]{43}");
  }

  private static String newBinding() {
    byte[] value = new byte[32];
    RANDOM.nextBytes(value);
    return Base64.getUrlEncoder().withoutPadding().encodeToString(value);
  }
}
