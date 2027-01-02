package com.tarimatwasi.quipu.auth.application.service;

import com.tarimatwasi.quipu.auth.application.port.out.AccountTakenException;
import com.tarimatwasi.quipu.auth.application.port.out.AccountTakenException.Taken;
import com.tarimatwasi.quipu.auth.application.port.out.UserRepositoryPort;
import com.tarimatwasi.quipu.auth.application.port.out.UserRepositoryPort.FailedLogin;
import com.tarimatwasi.quipu.auth.domain.DocumentType;
import com.tarimatwasi.quipu.auth.domain.Role;
import com.tarimatwasi.quipu.auth.domain.UserAccount;
import java.time.Duration;
import java.time.Instant;
import java.util.Collection;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import org.jspecify.annotations.Nullable;

/** The user store of the application tests: same behavior as the port, without a database. */
final class InMemoryUserRepository implements UserRepositoryPort {

  private record ResetToken(String hash, Instant expiresAt) {}

  private final Map<String, UserAccount> byDocument = new HashMap<>();
  private final Map<Long, UserAccount> byId = new HashMap<>();
  private final Map<Long, ResetToken> resetTokens = new HashMap<>();
  private final Map<Long, String> names = new HashMap<>();
  private final Set<Long> firstOffers = new HashSet<>();

  void openFirstOffer(Long id) {
    firstOffers.add(id);
  }

  @Override
  public boolean passkeyFirstOfferOpen(Long id) {
    return firstOffers.contains(id);
  }

  @Override
  public void closePasskeyFirstOffer(Long id) {
    firstOffers.remove(id);
  }

  @Override
  public long securityVersion(Long id) {
    return find(id).securityVersion();
  }

  void save(UserAccount user) {
    byDocument.put(user.documentType() + ":" + user.documentNumber(), user);
    byId.put(user.id(), user);
  }

  UserAccount find(Long id) {
    return Objects.requireNonNull(byId.get(id));
  }

  /** The stored hash of the account's reset code, if it has one. */
  Optional<String> storedResetHash(Long id) {
    return Optional.ofNullable(resetTokens.get(id)).map(ResetToken::hash);
  }

  @Override
  public List<UserAccount> findAllByGuestIds(Collection<Long> guestIds) {
    return byId.values().stream()
        .filter(user -> user.guestId() != null && guestIds.contains(user.guestId()))
        .toList();
  }

  @Override
  public Optional<UserAccount> findByDocument(DocumentType documentType, String documentNumber) {
    return Optional.ofNullable(byDocument.get(documentType + ":" + documentNumber));
  }

  @Override
  public Optional<UserAccount> findByDocumentForUpdate(
      DocumentType documentType, String documentNumber) {
    return findByDocument(documentType, documentNumber);
  }

  @Override
  public Optional<UserAccount> findByIdForUpdate(Long id) {
    return Optional.ofNullable(byId.get(id));
  }

  @Override
  public Optional<Long> findGuestIdOf(Long id) {
    return findById(id).flatMap(user -> Optional.ofNullable(user.guestId()));
  }

  @Override
  public Optional<UserAccount> findById(Long id) {
    return Optional.ofNullable(byId.get(id));
  }

  @Override
  public void changePassword(Long id, String newPasswordHash, Instant changedAt) {
    UserAccount user = find(id);
    save(withPassword(user, newPasswordHash, changedAt));
    resetTokens.remove(id);
  }

  @Override
  public Optional<UserAccount> findByEmail(String email) {
    return byId.values().stream().filter(u -> email.equalsIgnoreCase(u.email())).findFirst();
  }

  @Override
  public boolean emailBelongsToAnotherAccount(String email, Long accountId) {
    return findByEmail(email).filter(u -> !u.id().equals(accountId)).isPresent();
  }

  @Override
  public Optional<Instant> findResetTokenExpiry(Long id) {
    return Optional.ofNullable(resetTokens.get(id)).map(ResetToken::expiresAt);
  }

  @Override
  public void saveResetToken(Long id, String tokenHash, Instant expiresAt) {
    resetTokens.put(id, new ResetToken(tokenHash, expiresAt));
  }

  @Override
  public Optional<PendingReset> findPendingReset(String tokenHash) {
    return resetTokens.entrySet().stream()
        .filter(e -> e.getValue().hash().equals(tokenHash))
        .findFirst()
        .map(e -> new PendingReset(find(e.getKey()), e.getValue().expiresAt()));
  }

  @Override
  public long resetPassword(Long id, String newPasswordHash, Instant changedAt) {
    changePassword(id, newPasswordHash, changedAt);
    resetTokens.remove(id);
    return find(id).securityVersion();
  }

  @Override
  public long resetPasswordAndName(
      Long id, String newPasswordHash, Instant changedAt, String name) {
    long version = resetPassword(id, newPasswordHash, changedAt);
    names.put(id, name);
    return version;
  }

  @Override
  public Optional<String> findName(Long id) {
    return Optional.ofNullable(names.get(id));
  }

  /** TAR-127: an administrator that already activated its account. */
  void name(Long id, String name) {
    names.put(id, name);
  }

  @Override
  public FailedLogin registerFailedLogin(
      Long id, Instant now, int maxAttempts, Duration lockDuration) {
    UserAccount user = find(id);
    int attempts = user.failedLoginAttempts();
    Instant lockedUntil = user.lockedUntil();
    if (lockedUntil != null) {
      if (lockedUntil.isAfter(now)) {
        return new FailedLogin(true, true);
      }
      attempts = 0;
      lockedUntil = null;
    }
    attempts++;
    if (attempts >= maxAttempts) {
      lockedUntil = now.plus(lockDuration);
    }
    save(withLock(user, attempts, lockedUntil));
    return new FailedLogin(false, lockedUntil != null);
  }

  @Override
  public List<Long> setGuestAccountStatus(Long guestId, String status) {
    List<UserAccount> accounts = findAllByGuestIds(List.of(guestId));
    accounts.forEach(
        user ->
            save(
                new UserAccount(
                    user.id(),
                    user.email(),
                    user.documentType(),
                    user.documentNumber(),
                    user.passwordHash(),
                    user.role(),
                    user.guestId(),
                    user.mustChangePassword(),
                    status,
                    user.failedLoginAttempts(),
                    user.lockedUntil(),
                    user.passwordChangedAt(),
                    "INACTIVE".equals(status) && !user.isDisabled()
                        ? Math.incrementExact(user.securityVersion())
                        : user.securityVersion())));
    return "INACTIVE".equals(status) ? accounts.stream().map(UserAccount::id).toList() : List.of();
  }

  private long nextId = 1_000_000L;

  @Override
  public void insertGuestAccount(
      Long guestId,
      DocumentType documentType,
      String documentNumber,
      @Nullable String email,
      String unusablePasswordHash) {
    save(
        new UserAccount(
            nextId++,
            email,
            documentType,
            documentNumber,
            unusablePasswordHash,
            Role.GUEST,
            guestId,
            true,
            "ACTIVE",
            0,
            null,
            null,
            0L));
  }

  @Override
  public void insertNewGuestAccount(
      Long guestId,
      DocumentType documentType,
      String documentNumber,
      @Nullable String email,
      String unusablePasswordHash) {
    if (findByDocument(documentType, documentNumber).isPresent()) {
      throw new AccountTakenException(Taken.DOCUMENT, new IllegalStateException("document"));
    }
    if (email != null && findByEmail(email).isPresent()) {
      throw new AccountTakenException(Taken.EMAIL, new IllegalStateException("email"));
    }
    insertGuestAccount(guestId, documentType, documentNumber, email, unusablePasswordHash);
  }

  @Override
  public void changeEmail(Long id, String email) {
    Optional<UserAccount> holder = findByEmail(email);
    if (holder.isPresent() && !holder.get().id().equals(id)) {
      throw new AccountTakenException(Taken.EMAIL, new IllegalStateException("email"));
    }
    UserAccount user = find(id);
    save(
        new UserAccount(
            user.id(),
            email,
            user.documentType(),
            user.documentNumber(),
            user.passwordHash(),
            user.role(),
            user.guestId(),
            user.mustChangePassword(),
            user.status(),
            user.failedLoginAttempts(),
            user.lockedUntil(),
            user.passwordChangedAt(),
            user.securityVersion()));
    resetTokens.remove(id);
  }

  @Override
  public void changeGuestDocument(Long guestId, DocumentType documentType, String documentNumber) {
    findAllByGuestIds(List.of(guestId))
        .forEach(
            user ->
                save(
                    new UserAccount(
                        user.id(),
                        user.email(),
                        documentType,
                        documentNumber,
                        user.passwordHash(),
                        user.role(),
                        user.guestId(),
                        user.mustChangePassword(),
                        user.status(),
                        user.failedLoginAttempts(),
                        user.lockedUntil(),
                        user.passwordChangedAt(),
                        user.securityVersion())));
  }

  @Override
  public Optional<UserAccount> findByGuestIdForUpdate(Long guestId) {
    return findAllByGuestIds(List.of(guestId)).stream().findFirst();
  }

  @Override
  public void clearFailedLogins(Long id) {
    save(withLock(find(id), 0, null));
  }

  private static UserAccount withLock(
      UserAccount user, int attempts, @Nullable Instant lockedUntil) {
    return new UserAccount(
        user.id(),
        user.email(),
        user.documentType(),
        user.documentNumber(),
        user.passwordHash(),
        user.role(),
        user.guestId(),
        user.mustChangePassword(),
        user.status(),
        attempts,
        lockedUntil,
        user.passwordChangedAt(),
        user.securityVersion());
  }

  private static UserAccount withPassword(
      UserAccount user, String passwordHash, Instant changedAt) {
    return new UserAccount(
        user.id(),
        user.email(),
        user.documentType(),
        user.documentNumber(),
        passwordHash,
        user.role(),
        user.guestId(),
        false,
        user.status(),
        0,
        null,
        changedAt,
        Math.incrementExact(user.securityVersion()));
  }
}
