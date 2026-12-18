package com.tarimatwasi.quipu.auth.infrastructure.adapter.out.persistence;

import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.Base64;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class PasskeyStoreAdapter implements PasskeyStorePort {
  private final JdbcClient jdbc;

  PasskeyStoreAdapter(JdbcClient jdbc) {
    this.jdbc = jdbc;
  }

  @Override
  public boolean invited(long userId) {
    return jdbc.sql("SELECT EXISTS (SELECT 1 FROM passkey_invitation WHERE user_id = :userId)")
        .param("userId", userId)
        .query(Boolean.class)
        .single();
  }

  @Override
  public Optional<String> handleOf(long userId) {
    return jdbc.sql("SELECT user_handle FROM passkey_user WHERE user_id = :userId")
        .param("userId", userId)
        .query(String.class)
        .optional();
  }

  @Override
  public void createHandle(long userId, String handle) {
    jdbc.sql("INSERT INTO passkey_user (user_id, user_handle) VALUES (:userId, :handle)")
        .param("userId", userId)
        .param("handle", handle)
        .update();
  }

  @Override
  public List<StoredCredential> active(long userId) {
    return jdbc.sql(
            """
        SELECT * FROM passkey_credential
        WHERE user_id = :userId AND revoked_at IS NULL ORDER BY created_at, id
        """)
        .param("userId", userId)
        .query((rs, row) -> stored(rs))
        .list();
  }

  @Override
  public Optional<StoredCredential> active(String credentialId) {
    return jdbc.sql(
            """
        SELECT * FROM passkey_credential WHERE credential_id = :credentialId AND revoked_at IS NULL
        """)
        .param("credentialId", credentialId)
        .query((rs, row) -> stored(rs))
        .optional();
  }

  @Override
  public Optional<StoredPasskey> insert(
      long userId, String name, Credential credential, Instant now) {
    return jdbc.sql(
            """
        INSERT INTO passkey_credential (
            id, credential_id, user_id, public_key, attestation, signature_count, backup_eligible,
            backup_state, transports, name, created_at
        ) VALUES (
            :id, :credentialId, :userId, :publicKey, :attestation, :counter, :backupEligible,
            :backupState, :transports, :name, :now
        )
        ON CONFLICT (credential_id) DO NOTHING
        RETURNING id, name, created_at, last_used_at
        """)
        .param("id", UUID.randomUUID())
        .param("credentialId", credential.credentialId())
        .param("userId", userId)
        .param("publicKey", Base64.getUrlDecoder().decode(credential.publicKey()))
        .param("attestation", Base64.getUrlDecoder().decode(credential.attestation()))
        .param("counter", credential.counter())
        .param("backupEligible", credential.backupEligible())
        .param("backupState", credential.backupState())
        .param("transports", String.join(",", credential.transports()))
        .param("name", name)
        .param("now", timestamp(now))
        .query((rs, row) -> details(rs))
        .optional();
  }

  @Override
  public void used(UUID id, long counter, boolean backupState, Instant now) {
    jdbc.sql(
            """
        UPDATE passkey_credential
        SET last_used_at = :now, signature_count = :counter, backup_state = :backupState
        WHERE id = :id AND revoked_at IS NULL
        """)
        .param("id", id)
        .param("counter", counter)
        .param("backupState", backupState)
        .param("now", timestamp(now))
        .update();
  }

  @Override
  public boolean revoke(long userId, UUID id, Instant now) {
    return jdbc.sql(
                """
        UPDATE passkey_credential SET revoked_at = :now
        WHERE user_id = :userId AND id = :id AND revoked_at IS NULL
        """)
            .param("userId", userId)
            .param("id", id)
            .param("now", timestamp(now))
            .update()
        == 1;
  }

  @Override
  public List<UUID> revokeAll(long userId, Instant now) {
    return jdbc.sql(
            """
        UPDATE passkey_credential SET revoked_at = :now
        WHERE user_id = :userId AND revoked_at IS NULL RETURNING id
        """)
        .param("userId", userId)
        .param("now", timestamp(now))
        .query((rs, row) -> Objects.requireNonNull(rs.getObject("id", UUID.class)))
        .list();
  }

  @Override
  public void save(Ceremony ceremony) {
    Registration registration = ceremony.registration();
    jdbc.sql(
            """
        INSERT INTO passkey_ceremony (id, purpose, binding_hash, options, expires_at,
                                      user_id, security_version, name)
        VALUES (:id, :purpose, :binding, CAST(:options AS jsonb), :expiresAt,
                :userId, :version, :name)
        """)
        .param("id", ceremony.id())
        .param("purpose", ceremony.purpose().name())
        .param("binding", ceremony.bindingHash())
        .param("options", ceremony.options())
        .param("expiresAt", timestamp(ceremony.expiresAt()))
        .param("userId", registration == null ? null : registration.userId(), Types.BIGINT)
        .param(
            "version", registration == null ? null : registration.securityVersion(), Types.BIGINT)
        .param("name", registration == null ? null : registration.name(), Types.VARCHAR)
        .update();
  }

  @Override
  public Optional<Ceremony> consume(UUID id, Purpose purpose, String bindingHash) {
    return jdbc.sql(
            """
        DELETE FROM passkey_ceremony
        WHERE id = :id AND purpose = :purpose AND binding_hash = :binding
        RETURNING options, expires_at, user_id, security_version, name
        """)
        .param("id", id)
        .param("purpose", purpose.name())
        .param("binding", bindingHash)
        .query(
            (rs, row) ->
                new Ceremony(
                    id,
                    purpose,
                    bindingHash,
                    rs.getString("options"),
                    rs.getObject("expires_at", OffsetDateTime.class).toInstant(),
                    purpose == Purpose.LOGIN
                        ? null
                        : new Registration(
                            rs.getLong("user_id"),
                            rs.getLong("security_version"),
                            rs.getString("name"))))
        .optional();
  }

  @Override
  public int purgeExpired(Instant now, int batch) {
    return jdbc.sql(
            """
        DELETE FROM passkey_ceremony WHERE id IN (
            SELECT id FROM passkey_ceremony WHERE expires_at <= :now
            ORDER BY expires_at LIMIT :batch FOR UPDATE SKIP LOCKED
        )
        """)
        .param("now", timestamp(now))
        .param("batch", batch)
        .update();
  }

  private static StoredCredential stored(ResultSet rs) throws SQLException {
    String transports = rs.getString("transports");
    return new StoredCredential(
        details(rs),
        rs.getLong("user_id"),
        new Credential(
            rs.getString("credential_id"),
            Base64.getUrlEncoder().withoutPadding().encodeToString(rs.getBytes("public_key")),
            Base64.getUrlEncoder().withoutPadding().encodeToString(rs.getBytes("attestation")),
            rs.getLong("signature_count"),
            rs.getBoolean("backup_eligible"),
            rs.getBoolean("backup_state"),
            transports.isEmpty() ? Set.of() : Set.of(transports.split(","))));
  }

  private static StoredPasskey details(ResultSet rs) throws SQLException {
    OffsetDateTime lastUsed = rs.getObject("last_used_at", OffsetDateTime.class);
    return new StoredPasskey(
        rs.getObject("id", UUID.class),
        rs.getString("name"),
        rs.getObject("created_at", OffsetDateTime.class).toInstant(),
        lastUsed == null ? null : lastUsed.toInstant());
  }

  private static OffsetDateTime timestamp(Instant instant) {
    return instant.atOffset(ZoneOffset.UTC);
  }
}
