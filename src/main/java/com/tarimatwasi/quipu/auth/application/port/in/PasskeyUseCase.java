package com.tarimatwasi.quipu.auth.application.port.in;

import com.tarimatwasi.quipu.auth.application.port.in.LoginUseCase.LoginResult;
import java.time.Instant;
import java.util.List;
import java.util.UUID;
import org.jspecify.annotations.Nullable;

/** Discoverable passkey login and account-side management. */
public interface PasskeyUseCase {

  /** Availability and the exact browser origin for this deployment. */
  record Configuration(boolean enabled, @Nullable String origin) {}

  /** Authenticated account, session and security version taken from the access token. */
  record SessionProof(long userId, String sid, long securityVersion) {}

  /** Single-use ceremony identifier and the browser options in WebAuthn JSON format. */
  record Options(UUID ceremonyId, String publicKey) {}

  /** Metadata shown to the credential owner. The ID is for account management. */
  record Passkey(UUID id, String name, Instant createdAt, @Nullable Instant lastUsedAt) {}

  /** Why this account cannot currently register a passkey. */
  enum Ineligibility {
    RECOVERY_REQUIRED,
    ACCOUNT_UNAVAILABLE
  }

  /** Active credentials and the current registration eligibility of the caller. */
  record Passkeys(
      List<Passkey> credentials, boolean registrationAllowed, @Nullable Ineligibility reason) {}

  /** Reports whether the global pilot switch is on. */
  Configuration configuration();

  /** Refuses a write unless it comes from the exact enabled origin. */
  void requireOrigin(@Nullable String origin);

  /** Confirms the current password and binds registration to the full session. */
  Options beginRegistration(SessionProof session, @Nullable String currentPassword, String name);

  /** Consumes the challenge, rechecks eligibility and stores a verified credential. */
  Passkey finishRegistration(SessionProof session, UUID ceremonyId, String credential);

  /** Starts discoverable authentication bound to the browser cookie. */
  Options beginLogin(String browserBinding);

  /** Consumes the challenge and opens a normal session after verifying the assertion. */
  LoginResult finishLogin(String browserBinding, UUID ceremonyId, String credential);

  /** Lists credentials of the account named by a full session. */
  Passkeys list(SessionProof session);

  /** Confirms the password and revokes an active credential owned by the account. */
  void revoke(SessionProof session, UUID id, String currentPassword);

  /**
   * The first offer after activation is declined: from now on every registration asks the password.
   */
  void declineFirstOffer(SessionProof session);
}
