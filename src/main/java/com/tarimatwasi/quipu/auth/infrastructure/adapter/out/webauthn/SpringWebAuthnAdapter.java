package com.tarimatwasi.quipu.auth.infrastructure.adapter.out.webauthn;

import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Credential;
import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort;
import com.webauthn4j.converter.util.ObjectConverter;
import com.webauthn4j.data.attestation.AttestationObject;
import com.webauthn4j.util.exception.WebAuthnException;
import java.time.Duration;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.stream.Collectors;
import org.jspecify.annotations.Nullable;
import org.springframework.security.web.webauthn.api.AttestationConveyancePreference;
import org.springframework.security.web.webauthn.api.AuthenticatorAssertionResponse;
import org.springframework.security.web.webauthn.api.AuthenticatorAttestationResponse;
import org.springframework.security.web.webauthn.api.AuthenticatorSelectionCriteria;
import org.springframework.security.web.webauthn.api.AuthenticatorTransport;
import org.springframework.security.web.webauthn.api.Bytes;
import org.springframework.security.web.webauthn.api.CredentialRecord;
import org.springframework.security.web.webauthn.api.ImmutableCredentialRecord;
import org.springframework.security.web.webauthn.api.ImmutablePublicKeyCose;
import org.springframework.security.web.webauthn.api.ImmutablePublicKeyCredentialUserEntity;
import org.springframework.security.web.webauthn.api.PublicKeyCredential;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialCreationOptions;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialDescriptor;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialParameters;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialRequestOptions;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialRpEntity;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialType;
import org.springframework.security.web.webauthn.api.PublicKeyCredentialUserEntity;
import org.springframework.security.web.webauthn.api.ResidentKeyRequirement;
import org.springframework.security.web.webauthn.api.UserVerificationRequirement;
import org.springframework.security.web.webauthn.jackson.WebauthnJacksonModule;
import org.springframework.security.web.webauthn.management.ImmutableRelyingPartyRegistrationRequest;
import org.springframework.security.web.webauthn.management.MapPublicKeyCredentialUserEntityRepository;
import org.springframework.security.web.webauthn.management.MapUserCredentialRepository;
import org.springframework.security.web.webauthn.management.RelyingPartyAuthenticationRequest;
import org.springframework.security.web.webauthn.management.RelyingPartyPublicKey;
import org.springframework.security.web.webauthn.management.Webauthn4JRelyingPartyOperations;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

public class SpringWebAuthnAdapter implements WebAuthnPort {

  private static final Duration TIMEOUT = Duration.ofMinutes(5);
  private static final Set<String> TRANSPORTS =
      Set.of("usb", "nfc", "ble", "internal", "hybrid", "smart-card");
  private static final int FLAGS_INDEX = 32;
  private static final int BACKUP_ELIGIBLE = 0x08;
  private static final int BACKUP_STATE = 0x10;

  private final JsonMapper json =
      JsonMapper.builder().addModule(new WebauthnJacksonModule()).build();
  private final ObjectConverter cbor = new ObjectConverter();
  private final @Nullable String origin;
  private final PublicKeyCredentialRpEntity rp;

  public SpringWebAuthnAdapter(String rpId, @Nullable String origin) {
    this.origin = origin;
    this.rp = PublicKeyCredentialRpEntity.builder().id(rpId).name("Quipu").build();
  }

  @Override
  public boolean enabled() {
    return origin != null;
  }

  @Override
  public @Nullable String origin() {
    return origin;
  }

  @Override
  public String registrationOptions(String handle, String accountName, List<Credential> existing) {
    return json.writeValueAsString(creation(Bytes.random(), user(handle, accountName), existing));
  }

  @Override
  public String loginOptions() {
    return json.writeValueAsString(request(Bytes.random()));
  }

  @Override
  public Optional<VerifiedRegistration> verifyRegistration(String options, String credential) {
    try {
      JsonNode saved = json.readTree(options);
      JsonNode submitted = json.readTree(credential);
      Bytes id = credentialId(submitted);
      JsonNode response = submitted.path("response");
      Bytes attestation = bytes(response, "attestationObject");
      Bytes clientData = clientData(response);
      AttestationObject object =
          cbor.getCborMapper().readValue(attestation.getBytes(), AttestationObject.class);
      var attested =
          Objects.requireNonNull(object.getAuthenticatorData().getAttestedCredentialData());
      if (!id.equals(new Bytes(attested.getCredentialId()))) {
        return Optional.empty();
      }
      var proof = PublicKeyCredential.<AuthenticatorAttestationResponse>builder();
      proof.id(id.toBase64UrlString());
      proof.rawId(id);
      proof.type(PublicKeyCredentialType.PUBLIC_KEY);
      proof.response(
          AuthenticatorAttestationResponse.builder()
              .attestationObject(attestation)
              .clientDataJSON(clientData)
              .transports(transports(response))
              .build());
      PublicKeyCredentialUserEntity user =
          user(
              saved.path("user").path("id").asString(), saved.path("user").path("name").asString());
      var verified =
          verifier(
                  new MapPublicKeyCredentialUserEntityRepository(),
                  new MapUserCredentialRepository())
              .registerCredential(
                  new ImmutableRelyingPartyRegistrationRequest(
                      creation(bytes(saved, "challenge"), user, List.of()),
                      new RelyingPartyPublicKey(proof.build(), "Quipu")));
      return Optional.of(registeredCredential(verified, attestation));
    } catch (JacksonException
        | WebAuthnException
        | IllegalArgumentException
        | NullPointerException e) {
      return Optional.empty();
    }
  }

  @Override
  public Optional<Assertion> assertion(String credential) {
    try {
      JsonNode submitted = json.readTree(credential);
      return Optional.of(
          new Assertion(
              credentialId(submitted).toBase64UrlString(),
              bytes(submitted.path("response"), "userHandle").toBase64UrlString()));
    } catch (JacksonException | IllegalArgumentException e) {
      return Optional.empty();
    }
  }

  @Override
  public Optional<VerifiedAssertion> verifyLogin(
      String options, String credential, String handle, Credential stored) {
    try {
      JsonNode submitted = json.readTree(credential);
      JsonNode response = submitted.path("response");
      Bytes userHandle = bytes(response, "userHandle");
      Bytes authenticatorData = bytes(response, "authenticatorData");
      byte[] data = authenticatorData.getBytes();
      if (!userHandle.toBase64UrlString().equals(handle)
          || data.length <= FLAGS_INDEX
          || flag(data, BACKUP_ELIGIBLE) != stored.backupEligible()) {
        return Optional.empty();
      }
      Bytes id = credentialId(submitted);
      var records = credentialsForLogin(userHandle, stored);
      var users = new MapPublicKeyCredentialUserEntityRepository();
      users.save(user(handle, handle));
      var proof = PublicKeyCredential.<AuthenticatorAssertionResponse>builder();
      proof.id(id.toBase64UrlString());
      proof.rawId(id);
      proof.type(PublicKeyCredentialType.PUBLIC_KEY);
      proof.response(
          AuthenticatorAssertionResponse.builder()
              .authenticatorData(authenticatorData)
              .clientDataJSON(clientData(response))
              .signature(bytes(response, "signature"))
              .userHandle(userHandle)
              .build());
      verifier(users, records)
          .authenticate(
              new RelyingPartyAuthenticationRequest(
                  request(bytes(json.readTree(options), "challenge")), proof.build()));
      long counter = Objects.requireNonNull(records.findByCredentialId(id)).getSignatureCount();
      return Optional.of(new VerifiedAssertion(counter, flag(data, BACKUP_STATE)));
    } catch (JacksonException
        | WebAuthnException
        | IllegalArgumentException
        | NullPointerException e) {
      return Optional.empty();
    }
  }

  private static VerifiedRegistration registeredCredential(
      CredentialRecord verified, Bytes attestation) {
    Credential stored =
        new Credential(
            verified.getCredentialId().toBase64UrlString(),
            new Bytes(verified.getPublicKey().getBytes()).toBase64UrlString(),
            attestation.toBase64UrlString(),
            verified.getSignatureCount(),
            verified.isBackupEligible(),
            verified.isBackupState(),
            verified.getTransports().stream()
                .map(AuthenticatorTransport::getValue)
                .collect(Collectors.toUnmodifiableSet()));
    return new VerifiedRegistration(verified.getUserEntityUserId().toBase64UrlString(), stored);
  }

  private static MapUserCredentialRepository credentialsForLogin(
      Bytes userHandle, Credential stored) {
    var records = new MapUserCredentialRepository();
    records.save(
        ImmutableCredentialRecord.builder()
            .userEntityUserId(userHandle)
            .credentialId(Bytes.fromBase64(stored.credentialId()))
            .publicKey(new ImmutablePublicKeyCose(Bytes.fromBase64(stored.publicKey()).getBytes()))
            .signatureCount(stored.counter())
            .uvInitialized(true)
            .credentialType(PublicKeyCredentialType.PUBLIC_KEY)
            .backupEligible(stored.backupEligible())
            .backupState(stored.backupState())
            .transports(
                stored.transports().stream()
                    .map(AuthenticatorTransport::valueOf)
                    .collect(Collectors.toUnmodifiableSet()))
            .attestationObject(Bytes.fromBase64(stored.attestation()))
            .label("Quipu")
            .build());
    return records;
  }

  private Webauthn4JRelyingPartyOperations verifier(
      MapPublicKeyCredentialUserEntityRepository users, MapUserCredentialRepository credentials) {
    return new Webauthn4JRelyingPartyOperations(
        users, credentials, rp, Set.of(Objects.requireNonNull(origin)));
  }

  private PublicKeyCredentialCreationOptions creation(
      Bytes challenge, PublicKeyCredentialUserEntity user, List<Credential> existing) {
    return PublicKeyCredentialCreationOptions.builder()
        .rp(rp)
        .user(user)
        .challenge(challenge)
        .timeout(TIMEOUT)
        .attestation(AttestationConveyancePreference.NONE)
        .authenticatorSelection(
            AuthenticatorSelectionCriteria.builder()
                .residentKey(ResidentKeyRequirement.REQUIRED)
                .userVerification(UserVerificationRequirement.REQUIRED)
                .build())
        .pubKeyCredParams(
            PublicKeyCredentialParameters.EdDSA,
            PublicKeyCredentialParameters.ES256,
            PublicKeyCredentialParameters.RS256)
        .excludeCredentials(
            existing.stream()
                .map(
                    credential ->
                        PublicKeyCredentialDescriptor.builder()
                            .id(Bytes.fromBase64(credential.credentialId()))
                            // Sin transports la librería escribe "transports": null, y el navegador
                            // del móvil rechaza esas opciones (TypeError en
                            // parseCreationOptionsFromJSON).
                            .transports(
                                credential.transports().stream()
                                    .map(AuthenticatorTransport::valueOf)
                                    .collect(Collectors.toUnmodifiableSet()))
                            .build())
                .toList())
        .build();
  }

  private PublicKeyCredentialRequestOptions request(Bytes challenge) {
    return PublicKeyCredentialRequestOptions.builder()
        .rpId(rp.getId())
        .challenge(challenge)
        .timeout(TIMEOUT)
        .allowCredentials(List.of())
        .userVerification(UserVerificationRequirement.REQUIRED)
        .build();
  }

  private static PublicKeyCredentialUserEntity user(String handle, String name) {
    return ImmutablePublicKeyCredentialUserEntity.builder()
        .id(Bytes.fromBase64(handle))
        .name(name)
        .displayName(name)
        .build();
  }

  private static Bytes credentialId(JsonNode credential) {
    Bytes rawId = bytes(credential, "rawId");
    if (!"public-key".equals(credential.path("type").asString())
        || rawId.getBytes().length > 1023
        || !rawId.toBase64UrlString().equals(credential.path("id").asString())) {
      throw new IllegalArgumentException("Invalid credential envelope");
    }
    return rawId;
  }

  private Bytes clientData(JsonNode response) {
    Bytes bytes = bytes(response, "clientDataJSON");
    JsonNode data = json.readTree(bytes.getBytes());
    if (data.has("topOrigin")
        || (data.has("crossOrigin")
            && (!data.path("crossOrigin").isBoolean() || data.path("crossOrigin").asBoolean()))) {
      throw new IllegalArgumentException("Cross-origin WebAuthn is unavailable");
    }
    return bytes;
  }

  private static Bytes bytes(JsonNode node, String field) {
    String encoded = node.path(field).asString("");
    if (encoded.isEmpty() || encoded.length() > 24000) {
      throw new IllegalArgumentException("Invalid WebAuthn field");
    }
    Bytes value = Bytes.fromBase64(encoded);
    if (!encoded.equals(value.toBase64UrlString())) {
      throw new IllegalArgumentException("Invalid WebAuthn encoding");
    }
    return value;
  }

  private static List<AuthenticatorTransport> transports(JsonNode response) {
    return response
        .path("transports")
        .valueStream()
        .map(JsonNode::asString)
        .filter(TRANSPORTS::contains)
        .map(AuthenticatorTransport::valueOf)
        .distinct()
        .toList();
  }

  private static boolean flag(byte[] data, int mask) {
    return (data[FLAGS_INDEX] & mask) != 0;
  }
}
