package com.tarimatwasi.quipu.contract;

import static org.assertj.core.api.Assertions.assertThat;

import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Credential;
import com.tarimatwasi.quipu.auth.infrastructure.adapter.out.webauthn.SpringWebAuthnAdapter;
import java.util.Base64;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

class PasskeyVerifierTest {
  private static final String RP = "quipu-dev.tarimatwasi.com";
  private static final String ORIGIN = "https://" + RP;
  private static final JsonMapper JSON = JsonMapper.builder().build();
  private static final Base64.Encoder BASE64 = Base64.getUrlEncoder().withoutPadding();
  private static final String HANDLE = BASE64.encodeToString(new byte[32]);
  private final SpringWebAuthnAdapter verifier = new SpringWebAuthnAdapter(RP, ORIGIN);

  /**
   * A passkey registered without transports (the PC) must still be excluded with an array: the
   * browser rejects a null "transports" in excludeCredentials and the mobile registration fails.
   */
  @Test
  void excludedCredentialsAlwaysCarryTransportsAsAnArray() throws Exception {
    String id = BASE64.encodeToString(new byte[16]);
    var withoutTransports = new Credential(id, "", "", 0, false, false, Set.of());
    var withTransports =
        new Credential(
            BASE64.encodeToString(new byte[] {1, 2, 3}),
            "",
            "",
            0,
            false,
            false,
            Set.of("internal"));

    ObjectNode options =
        ceremony(
            verifier.registrationOptions(
                HANDLE, "Cuenta piloto", List.of(withoutTransports, withTransports)));
    var excluded = options.path("publicKey").path("excludeCredentials");

    assertThat(excluded.get(0).path("transports").isArray()).isTrue();
    assertThat(excluded.get(0).path("transports").isEmpty()).isTrue();
    assertThat(excluded.get(1).path("transports").get(0).asString()).isEqualTo("internal");
  }

  @Test
  void acceptsAnAuthenticatorWithoutACounterAndChecksItsBinding() throws Exception {
    var authenticator = new PasskeyAuthenticator();
    ObjectNode registration =
        ceremony(verifier.registrationOptions(HANDLE, "Cuenta piloto", List.of()));
    ObjectNode data = credential(authenticator.registration(registration, ORIGIN));
    data.withObjectProperty("response")
        .putArray("transports")
        .add("internal")
        .add("usb")
        .add("unknown");
    var registered =
        verifier
            .verifyRegistration(registration.path("publicKey").toString(), data.toString())
            .orElseThrow();
    assertThat(registered.userHandle()).isEqualTo(HANDLE);
    assertThat(registered.credential().transports()).containsExactlyInAnyOrder("internal", "usb");

    ObjectNode options = ceremony(verifier.loginOptions());
    String login = options.path("publicKey").toString();
    ObjectNode proof = credential(authenticator.assertion(options, ORIGIN, RP, true, 0));
    assertThat(verifier.verifyLogin(login, proof.toString(), HANDLE, registered.credential()))
        .isPresent();
    assertThat(verifier.verifyLogin(login, proof.toString(), "unrelated", registered.credential()))
        .isEmpty();
    var saved = registered.credential();
    var advancedCounter =
        new Credential(
            saved.credentialId(),
            saved.publicKey(),
            saved.attestation(),
            9,
            saved.backupEligible(),
            saved.backupState(),
            saved.transports());
    assertThat(verifier.verifyLogin(login, proof.toString(), HANDLE, advancedCounter)).isEmpty();
    var response = proof.withObjectProperty("response");
    byte[] authData = Base64.getUrlDecoder().decode(response.path("authenticatorData").asString());
    authData[32] |= 0x08;
    response.put("authenticatorData", BASE64.encodeToString(authData));
    assertThat(verifier.verifyLogin(login, proof.toString(), HANDLE, registered.credential()))
        .isEmpty();
    response.put("authenticatorData", BASE64.encodeToString(new byte[12]));
    assertThat(verifier.verifyLogin(login, proof.toString(), HANDLE, registered.credential()))
        .isEmpty();
  }

  @Test
  void registrationRequiresTheAttestedCredentialIdAndAFirstPartyContext() throws Exception {
    var authenticator = new PasskeyAuthenticator();
    ObjectNode options = ceremony(verifier.registrationOptions(HANDLE, "Cuenta piloto", List.of()));
    String encodedOptions = options.path("publicKey").toString();
    String valid = authenticator.registration(options, ORIGIN);
    ObjectNode altered = credential(valid);
    altered.put("id", HANDLE).put("rawId", HANDLE);
    assertThat(verifier.verifyRegistration(encodedOptions, altered.toString())).isEmpty();

    ObjectNode embedded = credential(valid);
    var response = embedded.withObjectProperty("response");
    byte[] encodedData = Base64.getUrlDecoder().decode(response.path("clientDataJSON").asString());
    var clientData = (ObjectNode) JSON.readTree(encodedData);
    clientData.put("crossOrigin", true);
    response.put("clientDataJSON", BASE64.encodeToString(JSON.writeValueAsBytes(clientData)));
    assertThat(verifier.verifyRegistration(encodedOptions, embedded.toString())).isEmpty();

    clientData.remove("crossOrigin");
    response.put("clientDataJSON", BASE64.encodeToString(JSON.writeValueAsBytes(clientData)));
    assertThat(verifier.verifyRegistration(encodedOptions, embedded.toString())).isPresent();

    clientData.put("topOrigin", ORIGIN);
    response.put("clientDataJSON", BASE64.encodeToString(JSON.writeValueAsBytes(clientData)));
    assertThat(verifier.verifyRegistration(encodedOptions, embedded.toString())).isEmpty();

    clientData.remove("topOrigin");
    clientData.put("crossOrigin", "false");
    response.put("clientDataJSON", BASE64.encodeToString(JSON.writeValueAsBytes(clientData)));
    assertThat(verifier.verifyRegistration(encodedOptions, embedded.toString())).isEmpty();
  }

  @Test
  void rejectsMalformedIdsAndMissingUserHandles() {
    ObjectNode proof =
        JSON.createObjectNode().put("id", HANDLE).put("rawId", HANDLE).put("type", "public-key");
    assertThat(verifier.assertion(proof.toString())).isEmpty();
    proof.putObject("response").put("userHandle", HANDLE);
    assertThat(verifier.assertion(proof.toString())).isPresent();

    proof.put("id", "another-id");
    assertThat(verifier.assertion(proof.toString())).isEmpty();
    proof.put("id", HANDLE).put("rawId", "x".repeat(24001));
    assertThat(verifier.assertion(proof.toString())).isEmpty();
    proof.put("rawId", HANDLE + "=");
    assertThat(verifier.assertion(proof.toString())).isEmpty();
    String oversized = BASE64.encodeToString(new byte[1024]);
    proof.put("id", oversized).put("rawId", oversized);
    assertThat(verifier.assertion(proof.toString())).isEmpty();
    proof.put("id", HANDLE).put("rawId", HANDLE).put("type", "other");
    assertThat(verifier.assertion(proof.toString())).isEmpty();
  }

  private static ObjectNode ceremony(String options) {
    var response = JSON.createObjectNode().put("ceremonyId", UUID.randomUUID().toString());
    response.set("publicKey", JSON.readTree(options));
    return response;
  }

  private static ObjectNode credential(String request) {
    return (ObjectNode) JSON.readTree(request).path("credential");
  }
}
