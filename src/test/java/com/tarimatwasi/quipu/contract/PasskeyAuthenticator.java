package com.tarimatwasi.quipu.contract;

import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.util.Base64;
import java.util.Map;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.dataformat.cbor.CBORMapper;

/** Produces WebAuthn wire messages with an independent ES256 key for each test credential. */
final class PasskeyAuthenticator {
  private static final JsonMapper JSON = JsonMapper.builder().build();
  private static final CBORMapper CBOR = new CBORMapper();
  private static final int UP = 1;
  private static final int UV = 4;
  private static final int AT = 64;
  private final byte[] id = new byte[32];
  private final KeyPair key;
  private String handle = "";

  PasskeyAuthenticator() throws GeneralSecurityException {
    new SecureRandom().nextBytes(id);
    KeyPairGenerator generator = KeyPairGenerator.getInstance("EC");
    generator.initialize(new ECGenParameterSpec("secp256r1"));
    key = generator.generateKeyPair();
  }

  String registration(JsonNode options, String origin) throws Exception {
    JsonNode publicKey = options.path("publicKey");
    handle = publicKey.path("user").path("id").asString();
    byte[] client = clientData(publicKey, "webauthn.create", origin);
    byte[] cose = coseKey();
    byte[] authData =
        ByteBuffer.allocate(37 + 16 + 2 + id.length + cose.length)
            .put(hash(publicKey.path("rp").path("id").asString().getBytes(StandardCharsets.UTF_8)))
            .put((byte) (UP | UV | AT))
            .putInt(0)
            .put(new byte[16])
            .putShort((short) id.length)
            .put(id)
            .put(cose)
            .array();
    byte[] attestation =
        CBOR.writeValueAsBytes(Map.of("fmt", "none", "attStmt", Map.of(), "authData", authData));
    return envelope(
        options,
        Map.of(
            "clientDataJSON",
            encode(client),
            "attestationObject",
            encode(attestation),
            "transports",
            new String[] {"internal"}));
  }

  String assertion(JsonNode options, String origin, String rpId, boolean verified, int counter)
      throws GeneralSecurityException {
    byte[] client = clientData(options.path("publicKey"), "webauthn.get", origin);
    byte[] authData =
        ByteBuffer.allocate(37)
            .put(hash(rpId.getBytes(StandardCharsets.UTF_8)))
            .put((byte) (verified ? UP | UV : UP))
            .putInt(counter)
            .array();
    Signature signature = Signature.getInstance("SHA256withECDSA");
    signature.initSign(key.getPrivate());
    signature.update(authData);
    signature.update(hash(client));
    return envelope(
        options,
        Map.of(
            "clientDataJSON",
            encode(client),
            "authenticatorData",
            encode(authData),
            "userHandle",
            handle,
            "signature",
            encode(signature.sign())));
  }

  private byte[] coseKey() {
    var point = ((ECPublicKey) key.getPublic()).getW();
    // CBOR map: kty=EC2, alg=ES256, crv=P-256, x and y as 32-byte strings.
    return ByteBuffer.allocate(77)
        .put(new byte[] {(byte) 0xa5, 1, 2, 3, 0x26, 0x20, 1, 0x21, 0x58, 0x20})
        .put(coordinate(point.getAffineX()))
        .put(new byte[] {0x22, 0x58, 0x20})
        .put(coordinate(point.getAffineY()))
        .array();
  }

  private static byte[] coordinate(BigInteger number) {
    byte[] coordinate = new byte[32];
    byte[] bytes = number.toByteArray();
    int length = Math.min(bytes.length, coordinate.length);
    System.arraycopy(bytes, bytes.length - length, coordinate, coordinate.length - length, length);
    return coordinate;
  }

  private static byte[] clientData(JsonNode options, String type, String origin) {
    return JSON.writeValueAsBytes(
        Map.of(
            "type",
            type,
            "challenge",
            options.path("challenge").asString(),
            "origin",
            origin,
            "crossOrigin",
            false));
  }

  private String envelope(JsonNode options, Map<String, ?> response) {
    return JSON.writeValueAsString(
        Map.of(
            "ceremonyId",
            options.path("ceremonyId").asString(),
            "credential",
            Map.of(
                "id",
                encode(id),
                "rawId",
                encode(id),
                "type",
                "public-key",
                "response",
                response)));
  }

  private static byte[] hash(byte[] bytes) throws GeneralSecurityException {
    return MessageDigest.getInstance("SHA-256").digest(bytes);
  }

  private static String encode(byte[] bytes) {
    return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
  }
}
