package com.tarimatwasi.quipu.auth.application.port.out;

import java.time.Instant;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import org.jspecify.annotations.Nullable;

public interface PasskeyStorePort {

  enum Purpose {
    REGISTER,
    LOGIN
  }

  record Registration(long userId, long securityVersion, String name) {}

  record Ceremony(
      UUID id,
      Purpose purpose,
      String bindingHash,
      String options,
      Instant expiresAt,
      @Nullable Registration registration) {}

  record Credential(
      String credentialId,
      String publicKey,
      String attestation,
      long counter,
      boolean backupEligible,
      boolean backupState,
      Set<String> transports) {}

  record StoredPasskey(UUID id, String name, Instant createdAt, @Nullable Instant lastUsedAt) {}

  record StoredCredential(StoredPasskey details, long userId, Credential credential) {}

  boolean invited(long userId);

  Optional<String> handleOf(long userId);

  void createHandle(long userId, String handle);

  List<StoredCredential> active(long userId);

  Optional<StoredCredential> active(String credentialId);

  Optional<StoredPasskey> insert(long userId, String name, Credential credential, Instant now);

  void used(UUID id, long counter, boolean backupState, Instant now);

  boolean revoke(long userId, UUID id, Instant now);

  List<UUID> revokeAll(long userId, Instant now);

  void save(Ceremony ceremony);

  /** Atomically deletes and returns the matching challenge. */
  Optional<Ceremony> consume(UUID id, Purpose purpose, String bindingHash);

  int purgeExpired(Instant now, int batch);
}
