package com.tarimatwasi.quipu.bff.infrastructure.adapter.in.rest.auth.controller;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatExceptionOfType;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.tarimatwasi.quipu.auth.application.port.in.NoActiveSessionException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyLoginException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Options;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.SessionProof;
import com.tarimatwasi.quipu.bff.infrastructure.adapter.in.rest.auth.controller.PasskeyBffController.VerificationRequest;
import com.tarimatwasi.quipu.shared.access.AccessSessions;
import java.util.List;
import java.util.UUID;
import org.jspecify.annotations.Nullable;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.NullAndEmptySource;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.http.HttpHeaders;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationToken;
import tools.jackson.databind.json.JsonMapper;

class PasskeyBffControllerTest {
  private static final String BINDING = "a".repeat(43);
  private static final SessionProof SESSION = new SessionProof(42, "session", 3);
  private static final UUID CEREMONY = UUID.randomUUID();
  private static final JsonMapper JSON = JsonMapper.builder().build();

  private final PasskeyUseCase passkeys = mock(PasskeyUseCase.class);
  private final PasskeyBffController controller =
      new PasskeyBffController(passkeys, mock(AuthBffController.class), JSON);

  @Test
  void extendsAValidBrowserBindingAndReplacesAnInvalidOne() {
    when(passkeys.beginLogin(anyString())).thenReturn(new Options(CEREMONY, "{}"));
    var servlet = new MockHttpServletRequest();
    String existing =
        controller.loginOptions(BINDING, servlet).getHeaders().getFirst(HttpHeaders.SET_COOKIE);
    String replacement =
        controller.loginOptions("invalid", servlet).getHeaders().getFirst(HttpHeaders.SET_COOKIE);
    assertThat(existing).startsWith("__Secure-quipu-passkey=" + BINDING + ";");
    assertThat(replacement).startsWith("__Secure-quipu-passkey=").doesNotContain("invalid");
    verify(passkeys).beginLogin(BINDING);
  }

  @ParameterizedTest
  @NullAndEmptySource
  @ValueSource(strings = {"invalid"})
  void cannotVerifyLoginWithoutAWellFormedBrowserBinding(@Nullable String cookie) {
    var request = new VerificationRequest(CEREMONY, JSON.createObjectNode());

    assertThatExceptionOfType(PasskeyLoginException.class)
        .isThrownBy(
            () ->
                controller.verifyLogin(
                    request, cookie, new MockHttpServletRequest(), new MockHttpServletResponse()));
  }

  @Test
  void consumesAChallengeEvenWhenTheCredentialShapeOrSizeIsInvalid() {
    var auth = jwt("42", true, false);
    var primitive = new VerificationRequest(CEREMONY, JSON.readTree("7"));
    UUID other = UUID.randomUUID();
    var oversized =
        new VerificationRequest(other, JSON.createObjectNode().put("proof", "x".repeat(33_000)));

    controller.verifyRegistration(primitive, auth, new MockHttpServletRequest());
    controller.verifyRegistration(oversized, auth, new MockHttpServletRequest());

    verify(passkeys).finishRegistration(SESSION, CEREMONY, "{}");
    verify(passkeys).finishRegistration(SESSION, other, "{}");
  }

  @Test
  void rejectsPrincipalsWithoutAFullSignedSession() {
    var password = UsernamePasswordAuthenticationToken.unauthenticated("42", "example");
    assertThatExceptionOfType(NoActiveSessionException.class)
        .isThrownBy(() -> controller.list(password));
    assertThatExceptionOfType(NoActiveSessionException.class)
        .isThrownBy(() -> controller.list(jwt("42", false, false)));
    assertThatExceptionOfType(NoActiveSessionException.class)
        .isThrownBy(() -> controller.list(jwt("42", true, true)));
    assertThatExceptionOfType(NoActiveSessionException.class)
        .isThrownBy(() -> controller.list(jwt("invalid", true, false)));
  }

  private static JwtAuthenticationToken jwt(String userId, boolean version, boolean temporary) {
    var builder =
        Jwt.withTokenValue("test-token")
            .header("alg", "none")
            .claim(AccessSessions.SESSION_ID_CLAIM, "session");
    if (version) {
      builder.claim(AccessSessions.SECURITY_VERSION_CLAIM, 3L);
    }
    var authorities =
        temporary
            ? List.of(new SimpleGrantedAuthority(AccessSessions.TEMPORARY_AUTHORITY))
            : List.<SimpleGrantedAuthority>of();
    return new JwtAuthenticationToken(builder.build(), authorities, userId);
  }
}
