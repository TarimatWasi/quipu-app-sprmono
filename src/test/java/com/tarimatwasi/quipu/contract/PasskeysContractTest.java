package com.tarimatwasi.quipu.contract;

import static com.atlassian.oai.validator.mockmvc.OpenApiValidationMatchers.openApi;
import static com.tarimatwasi.quipu.support.BrowserCsrf.csrf;
import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import com.tarimatwasi.quipu.shared.hashing.Sha256;
import com.tarimatwasi.quipu.support.PostgresContainers;
import com.tarimatwasi.quipu.support.TestIds;
import com.tarimatwasi.quipu.support.TestTables;
import jakarta.servlet.http.Cookie;
import java.time.Duration;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.Callable;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.context.ImportTestcontainers;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultMatcher;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

@SpringBootTest(
    properties = {
      "app.passkeys.enabled=true",
      "app.passkeys.rp-id=quipu-dev.tarimatwasi.com",
      "app.cors.allowed-origin=https://quipu-dev.tarimatwasi.com",
      "app.rate-limit.per-minute=1000",
      "app.rate-limit.per-account-per-minute=1000"
    })
@AutoConfigureMockMvc
@ImportTestcontainers(PostgresContainers.class)
class PasskeysContractTest {
  private static final String RP = "quipu-dev.tarimatwasi.com";
  private static final String ORIGIN = "https://" + RP;
  private static final String ROOT = "/bff/auth/passkeys";
  private static final String DOCUMENT = "99887766";
  private static final String PASSWORD = "Viaje-seguro-123";
  private static final String NEW_PASSWORD = "Nueva-segura-456";
  private static final String RESET_CODE = "test-recovery-code";
  private static final JsonMapper JSON = JsonMapper.builder().build();
  private static final ResultMatcher CONTRACT = openApi().isValid(ContractSpec.PATH);
  private static final ResultMatcher NO_STORE = header().string("Cache-Control", "no-store");

  @Autowired MockMvc mvc;
  @Autowired JdbcTemplate jdbc;
  @Autowired PasswordEncoder encoder;

  @BeforeEach
  void clear() {
    TestTables.clear(jdbc);
  }

  @ParameterizedTest
  @ValueSource(strings = {"ADMIN", "GUEST"})
  void registerSignInRestoreAndRevoke(String role) throws Exception {
    account(role, "piloto@example.test", false);
    Cookie initial = passwordLogin(PASSWORD);
    var authenticator = new PasskeyAuthenticator();
    var key = register(initial, authenticator, "ADMIN".equals(role));

    var login = beginLogin();
    var proof = assertion(authenticator, login, 1);
    var result =
        mvc.perform(verifyLogin(login, proof))
            .andExpectAll(status().isOk(), jsonPath("$.role").value(role), CONTRACT, NO_STORE)
            .andReturn()
            .getResponse();
    assertThat(cookie(result, "sessionToken").isHttpOnly()).isTrue();
    assertThat(cookie(result, "refreshToken").getSecure()).isTrue();
    assertThat(result.getCookie("XSRF-TOKEN")).isNotNull();
    Cookie active = cookie(result, "sessionToken");
    mvc.perform(get("/bff/auth/me").cookie(active)).andExpect(status().isOk());
    mvc.perform(get(ROOT).cookie(active))
        .andExpectAll(
            status().isOk(),
            jsonPath("$.credentials[0].id").value(key),
            jsonPath("$.credentials[0].lastUsedAt").isNotEmpty(),
            CONTRACT,
            NO_STORE);
    mvc.perform(verifyLogin(login, proof)).andExpect(status().isUnauthorized());

    mvc.perform(
            jsonPost(ROOT + "/" + key + "/revoke", Map.of("currentPassword", PASSWORD))
                .cookie(active))
        .andExpectAll(status().isNoContent(), CONTRACT, NO_STORE);
    mvc.perform(get("/bff/auth/me").cookie(active)).andExpect(status().isOk());
    mvc.perform(
            jsonPost(ROOT + "/" + key + "/revoke", Map.of("currentPassword", PASSWORD))
                .cookie(active))
        .andExpect(status().isNotFound());
    var fresh = beginLogin();
    mvc.perform(verifyLogin(fresh, assertion(authenticator, fresh, 2)))
        .andExpect(status().isUnauthorized())
        .andExpect(jsonPath("$.code").value("AUTH_PASSKEY_INVALID"));
  }

  @Test
  void requiresCsrfRecoveryAndCurrentPassword() throws Exception {
    long id = account("ADMIN", null, false);
    Cookie access = passwordLogin(PASSWORD);
    mvc.perform(get(ROOT + "/config")).andExpectAll(status().isOk(), NO_STORE, CONTRACT);
    mvc.perform(post(ROOT + "/login/options").header("Origin", ORIGIN))
        .andExpect(status().isForbidden());
    mvc.perform(get(ROOT).cookie(access))
        .andExpect(jsonPath("$.reason").value("RECOVERY_REQUIRED"));
    mvc.perform(registrationOptions(access, PASSWORD)).andExpect(status().isForbidden());

    jdbc.update("UPDATE users SET email = 'piloto@example.test' WHERE id = ?", id);
    mvc.perform(registrationOptions(access, "wrong"))
        .andExpectAll(status().isForbidden(), jsonPath("$.field").value("currentPassword"));
    mvc.perform(registrationOptions(access, PASSWORD)).andExpect(status().isOk());
  }

  @Test
  void requiresAFullSession() throws Exception {
    account("ADMIN", "piloto@example.test", true);
    mvc.perform(registrationOptions(passwordLogin(PASSWORD), PASSWORD))
        .andExpect(status().isForbidden());
    mvc.perform(get(ROOT)).andExpect(status().isUnauthorized());
  }

  @Test
  void checksLoginBrowserBindingExpiryOriginRpAndLocalVerification() throws Exception {
    account("ADMIN", "piloto@example.test", false);
    var authenticator = new PasskeyAuthenticator();
    register(passwordLogin(PASSWORD), authenticator);

    var wrongBrowser = beginLogin();
    mvc.perform(
            post(ROOT + "/login/verify")
                .with(csrf())
                .header("Origin", ORIGIN)
                .contentType(MediaType.APPLICATION_JSON)
                .content(assertion(authenticator, wrongBrowser, 1)))
        .andExpect(status().isUnauthorized());

    var expired = beginLogin();
    jdbc.update(
        "UPDATE passkey_ceremony SET expires_at = now() - interval '1 minute'"
            + " WHERE id::text = ?",
        expired.json().path("ceremonyId").asString());
    mvc.perform(verifyLogin(expired, assertion(authenticator, expired, 1)))
        .andExpect(status().isUnauthorized());

    var otherOrigin = beginLogin();
    mvc.perform(
            verifyLogin(
                otherOrigin,
                authenticator.assertion(
                    otherOrigin.json(), "https://preview.example.test", RP, true, 1)))
        .andExpect(status().isUnauthorized());
    mvc.perform(verifyLogin(otherOrigin, assertion(authenticator, otherOrigin, 1)))
        .andExpect(status().isUnauthorized());

    var otherRp = beginLogin();
    mvc.perform(
            verifyLogin(
                otherRp,
                authenticator.assertion(otherRp.json(), ORIGIN, "tarimatwasi.com", true, 1)))
        .andExpect(status().isUnauthorized());

    var unverified = beginLogin();
    mvc.perform(
            verifyLogin(
                unverified, authenticator.assertion(unverified.json(), ORIGIN, RP, false, 1)))
        .andExpect(status().isUnauthorized());
    var valid = beginLogin();
    mvc.perform(verifyLogin(valid, assertion(authenticator, valid, 1))).andExpect(status().isOk());
    var oldCounter = beginLogin();
    mvc.perform(verifyLogin(oldCounter, assertion(authenticator, oldCounter, 1)))
        .andExpect(status().isUnauthorized());
  }

  @Test
  void changingThePasswordKeepsPasskeysAndInvalidatesPendingRegistration() throws Exception {
    account("ADMIN", "piloto@example.test", false);
    Cookie original = passwordLogin(PASSWORD);
    var authenticator = new PasskeyAuthenticator();
    String id = register(original, authenticator);
    JsonNode pending = registrationOptionsJson(original);
    var changed =
        mvc.perform(
                jsonPost(
                        "/bff/auth/change-password",
                        Map.of("currentPassword", PASSWORD, "newPassword", NEW_PASSWORD))
                    .cookie(original))
            .andExpect(status().isNoContent())
            .andReturn()
            .getResponse();
    Cookie current = cookie(changed, "sessionToken");
    mvc.perform(
            proofPost(
                ROOT + "/registration/verify",
                new PasskeyAuthenticator().registration(pending, ORIGIN),
                current))
        .andExpect(status().isForbidden());
    mvc.perform(get(ROOT).cookie(current)).andExpect(jsonPath("$.credentials[0].id").value(id));
    var login = beginLogin();
    mvc.perform(verifyLogin(login, assertion(authenticator, login, 1))).andExpect(status().isOk());
  }

  @Test
  void exactlyOneRequestConsumesTheSameChallenge() throws Exception {
    account("ADMIN", "piloto@example.test", false);
    var authenticator = new PasskeyAuthenticator();
    register(passwordLogin(PASSWORD), authenticator);
    var login = beginLogin();
    String proof = assertion(authenticator, login, 1);
    Callable<Integer> verify =
        () -> mvc.perform(verifyLogin(login, proof)).andReturn().getResponse().getStatus();

    assertThat(race(verify, verify)).containsExactlyInAnyOrder(200, 401);
  }

  @Test
  void resettingWhileLoginAndRegistrationAreFinishingInvalidatesBoth() throws Exception {
    long id = account("ADMIN", "piloto@example.test", false);
    Cookie old = passwordLogin(PASSWORD);
    var authenticator = new PasskeyAuthenticator();
    register(old, authenticator);
    var login = beginLogin();
    String assertion = assertion(authenticator, login, 1);
    JsonNode creation = registrationOptionsJson(old);
    String newCredential = new PasskeyAuthenticator().registration(creation, ORIGIN);

    jdbc.update(
        "UPDATE users SET reset_token_hash = ?, reset_token_expires_at = ? WHERE id = ?",
        Sha256.hex(RESET_CODE),
        OffsetDateTime.now(ZoneOffset.UTC).plus(Duration.ofMinutes(30)),
        id);
    Callable<MockHttpServletResponse> reset =
        () ->
            mvc.perform(
                    jsonPost(
                        "/bff/auth/reset-password",
                        Map.of("code", RESET_CODE, "newPassword", NEW_PASSWORD)))
                .andReturn()
                .getResponse();
    Callable<MockHttpServletResponse> finishLogin =
        () -> mvc.perform(verifyLogin(login, assertion)).andReturn().getResponse();
    Callable<MockHttpServletResponse> finishRegistration =
        () ->
            mvc.perform(proofPost(ROOT + "/registration/verify", newCredential, old))
                .andReturn()
                .getResponse();

    var outcomes = race(reset, finishLogin, finishRegistration);
    assertThat(outcomes.get(0).getStatus()).isEqualTo(204);
    assertThat(outcomes.get(1).getStatus()).isIn(200, 401);
    assertThat(outcomes.get(2).getStatus()).isIn(201, 401, 403);
    mvc.perform(get("/bff/auth/me").cookie(old)).andExpect(status().isUnauthorized());
    Cookie racingSession = outcomes.get(1).getCookie("sessionToken");
    if (racingSession != null) {
      mvc.perform(get("/bff/auth/me").cookie(racingSession)).andExpect(status().isUnauthorized());
    }
    var fresh = beginLogin();
    mvc.perform(verifyLogin(fresh, assertion(authenticator, fresh, 2)))
        .andExpect(status().isUnauthorized());
    mvc.perform(get(ROOT).cookie(passwordLogin(NEW_PASSWORD)))
        .andExpect(jsonPath("$.credentials").isEmpty());
    assertThat(
            jdbc.queryForObject(
                "SELECT count(*) FROM passkey_credential WHERE revoked_at IS NULL", Integer.class))
        .isZero();
  }

  private long account(String role, String email, boolean pending) {
    Long guest = null;
    if ("GUEST".equals(role)) {
      guest = TestIds.next();
      jdbc.update(
          "INSERT INTO guests (id, document_type, document_number, guest_type, status)"
              + " VALUES (?, 'DNI', ?, 'TEMPORARY', 'ACTIVE')",
          guest,
          DOCUMENT);
    }
    long userId = TestIds.next();
    jdbc.update(
        "INSERT INTO users (id, email, document_type, document_number, password_hash, role,"
            + " guest_id, must_change_password, status, name)"
            + " VALUES (?, ?, 'DNI', ?, ?, ?, ?, ?, 'ACTIVE', 'Cuenta piloto')",
        userId,
        email,
        DOCUMENT,
        encoder.encode(PASSWORD),
        role,
        guest,
        pending);
    return userId;
  }

  private Cookie passwordLogin(String password) throws Exception {
    var response =
        mvc.perform(
                jsonPost(
                    "/bff/auth/login",
                    Map.of(
                        "documentType", "DNI", "documentNumber", DOCUMENT, "password", password)))
            .andExpect(status().isOk())
            .andReturn()
            .getResponse();
    return cookie(response, "sessionToken");
  }

  private String register(Cookie access, PasskeyAuthenticator authenticator) throws Exception {
    return register(access, authenticator, true);
  }

  private String register(Cookie access, PasskeyAuthenticator authenticator, boolean transports)
      throws Exception {
    JsonNode options = registrationOptionsJson(access);
    var proof = (ObjectNode) JSON.readTree(authenticator.registration(options, ORIGIN));
    if (!transports) {
      proof.withObjectProperty("credential").withObjectProperty("response").remove("transports");
    }
    var response =
        mvc.perform(proofPost(ROOT + "/registration/verify", proof.toString(), access))
            .andExpectAll(status().isCreated(), CONTRACT, NO_STORE)
            .andReturn()
            .getResponse();
    return JSON.readTree(response.getContentAsString()).path("id").asString();
  }

  private JsonNode registrationOptionsJson(Cookie access) throws Exception {
    return JSON.readTree(
        mvc.perform(registrationOptions(access, PASSWORD))
            .andExpectAll(
                status().isOk(),
                CONTRACT,
                NO_STORE,
                jsonPath("$.publicKey.authenticatorSelection.residentKey").value("required"),
                jsonPath("$.publicKey.authenticatorSelection.userVerification").value("required"),
                jsonPath("$.publicKey.attestation").value("none"))
            .andReturn()
            .getResponse()
            .getContentAsString());
  }

  private LoginOptions beginLogin() throws Exception {
    var response =
        mvc.perform(post(ROOT + "/login/options").with(csrf()).header("Origin", ORIGIN))
            .andExpectAll(
                status().isOk(),
                CONTRACT,
                NO_STORE,
                jsonPath("$.publicKey.allowCredentials").isEmpty(),
                jsonPath("$.publicKey.userVerification").value("required"))
            .andReturn()
            .getResponse();
    Cookie browser = cookie(response, "__Secure-quipu-passkey");
    assertThat(browser.isHttpOnly() && browser.getSecure()).isTrue();
    assertThat(browser.getAttribute("SameSite")).isEqualTo("Lax");
    assertThat(browser.getMaxAge()).isEqualTo(300);
    return new LoginOptions(JSON.readTree(response.getContentAsString()), browser);
  }

  @Test
  void theFirstOfferDeclinedAsksThePasswordFromThenOn() throws Exception {
    long id = account("ADMIN", "piloto@example.test", false);
    jdbc.update("UPDATE users SET passkey_first_offer = true WHERE id = ?", id);
    Cookie access = passwordLogin(PASSWORD);

    mvc.perform(registrationOptions(access, "no-es-la-clave"))
        .andExpectAll(status().isOk(), CONTRACT);
    mvc.perform(
            post(ROOT + "/first-offer/decline")
                .with(csrf())
                .header("Origin", ORIGIN)
                .cookie(access))
        .andExpectAll(status().isNoContent(), CONTRACT, NO_STORE);
    mvc.perform(registrationOptions(access, "no-es-la-clave"))
        .andExpectAll(status().isForbidden(), jsonPath("$.field").value("currentPassword"));
  }

  private static MockHttpServletRequestBuilder registrationOptions(Cookie access, String password) {
    return jsonPost(
            ROOT + "/registration/options",
            Map.of("currentPassword", password, "name", "Mi dispositivo"))
        .cookie(access);
  }

  private static String assertion(
      PasskeyAuthenticator authenticator, LoginOptions login, int counter) throws Exception {
    return authenticator.assertion(login.json(), ORIGIN, RP, true, counter);
  }

  private static MockHttpServletRequestBuilder verifyLogin(LoginOptions login, String proof) {
    return proofPost(ROOT + "/login/verify", proof, login.cookie());
  }

  private static MockHttpServletRequestBuilder jsonPost(String path, Map<String, ?> body) {
    return post(path)
        .with(csrf())
        .header("Origin", ORIGIN)
        .contentType(MediaType.APPLICATION_JSON)
        .content(JSON.writeValueAsString(body));
  }

  private static MockHttpServletRequestBuilder proofPost(String path, String proof, Cookie cookie) {
    return post(path)
        .with(csrf())
        .header("Origin", ORIGIN)
        .contentType(MediaType.APPLICATION_JSON)
        .content(proof)
        .cookie(cookie);
  }

  private static Cookie cookie(MockHttpServletResponse response, String name) {
    return Objects.requireNonNull(response.getCookie(name), name);
  }

  @SafeVarargs
  private static <T> List<T> race(Callable<T>... requests) throws Exception {
    var start = new CountDownLatch(1);
    try (var workers = Executors.newVirtualThreadPerTaskExecutor()) {
      var futures = new ArrayList<Future<T>>();
      for (Callable<T> request : requests) {
        futures.add(
            workers.submit(
                () -> {
                  start.await();
                  return request.call();
                }));
      }
      start.countDown();
      var answers = new ArrayList<T>();
      for (var future : futures) answers.add(future.get(20, TimeUnit.SECONDS));
      return answers;
    }
  }

  private record LoginOptions(JsonNode json, Cookie cookie) {}
}
