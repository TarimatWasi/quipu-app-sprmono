package com.tarimatwasi.quipu.auth.infrastructure.adapter.out.persistence;

import com.tarimatwasi.quipu.auth.domain.DocumentType;
import com.tarimatwasi.quipu.auth.domain.Role;
import com.tarimatwasi.quipu.auth.domain.UserAccount;
import com.tarimatwasi.quipu.shared.adapter.out.persistence.AuditorJpaEntity;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.EntityListeners;
import jakarta.persistence.EnumType;
import jakarta.persistence.Enumerated;
import jakarta.persistence.Table;
import java.time.Duration;
import java.time.Instant;
import java.util.Objects;
import org.jspecify.annotations.Nullable;
import org.springframework.data.jpa.domain.AbstractAuditable;
import org.springframework.data.jpa.domain.support.AuditingEntityListener;

@Entity
@EntityListeners(AuditingEntityListener.class)
@Table(name = "users")
public class UserJpaEntity extends AbstractAuditable<AuditorJpaEntity, Long> {

  private @Nullable String email;

  /** TAR-127 (A0.5): the full name of an administrator, written when activating the account. */
  @Column(name = "name")
  private @Nullable String name;

  @Column(name = "document_type")
  @Enumerated(EnumType.STRING)
  private DocumentType documentType;

  @Column(name = "document_number")
  private String documentNumber;

  @Column(name = "password_hash")
  private String passwordHash;

  @Enumerated(EnumType.STRING)
  private Role role;

  @Column(name = "guest_id")
  private Long guestId;

  @Column(name = "must_change_password")
  private boolean mustChangePassword;

  @Column(name = "passkey_first_offer", nullable = false)
  private boolean passkeyFirstOffer;

  private String status;

  @Column(name = "failed_login_attempts")
  private short failedLoginAttempts;

  @Column(name = "locked_until")
  private @Nullable Instant lockedUntil;

  @Column(name = "password_changed_at")
  private @Nullable Instant passwordChangedAt;

  @Column(name = "security_version")
  private long securityVersion;

  @Column(name = "reset_token_hash")
  private @Nullable String resetTokenHash;

  @Column(name = "reset_token_expires_at")
  private @Nullable Instant resetTokenExpiresAt;

  protected UserJpaEntity() {}

  /** A new password also kills a recovery code that was emailed before it. */
  public @Nullable String name() {
    return name;
  }

  /** TAR-127 (A0.5): set once, when the administrator activates the account. */
  public void name(String name) {
    this.name = name;
  }

  public void changePassword(String newPasswordHash, Instant changedAt) {
    if (mustChangePassword) {
      passkeyFirstOffer = true;
    }
    this.securityVersion = Math.incrementExact(securityVersion);
    this.passwordHash = newPasswordHash;
    this.passwordChangedAt = changedAt;
    this.mustChangePassword = false;
    this.resetTokenHash = null;
    this.resetTokenExpiresAt = null;
    clearFailedLogins();
  }

  /**
   * The first passkey offer after activation: open until it is declined or a passkey is registered.
   */
  public boolean passkeyFirstOffer() {
    return passkeyFirstOffer;
  }

  public void closePasskeyFirstOffer() {
    this.passkeyFirstOffer = false;
  }

  /**
   * SEG-06: an expired lock restarts the count; reaching the limit locks the account. Returns true,
   * changing nothing, if the account is already locked.
   */
  public boolean registerFailedLogin(Instant now, int maxAttempts, Duration lockDuration) {
    if (lockedUntil != null) {
      if (lockedUntil.isAfter(now)) {
        return true;
      }
      clearFailedLogins();
    }
    failedLoginAttempts++;
    if (failedLoginAttempts >= maxAttempts) {
      lockedUntil = now.plus(lockDuration);
    }
    return false;
  }

  public void clearFailedLogins() {
    this.failedLoginAttempts = 0;
    this.lockedUntil = null;
  }

  public @Nullable Instant resetTokenExpiresAt() {
    return resetTokenExpiresAt;
  }

  public void replaceResetToken(String tokenHash, Instant expiresAt) {
    this.resetTokenHash = tokenHash;
    this.resetTokenExpiresAt = expiresAt;
  }

  public UserAccount toDomain() {
    return new UserAccount(
        Objects.requireNonNull(getId()),
        email,
        documentType,
        documentNumber,
        passwordHash,
        role,
        guestId,
        mustChangePassword,
        status,
        failedLoginAttempts,
        lockedUntil,
        passwordChangedAt,
        securityVersion);
  }
}
