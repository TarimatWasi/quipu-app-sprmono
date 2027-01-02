package com.tarimatwasi.quipu.auth.application.service;

import com.tarimatwasi.quipu.auth.application.port.in.CurrentPasswordMismatchException;
import com.tarimatwasi.quipu.auth.application.port.in.LoginUseCase.LoginResult;
import com.tarimatwasi.quipu.auth.application.port.in.NoActiveSessionException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyLoginException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyRegistrationException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUnavailableException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Ceremony;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Purpose;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Registration;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.StoredCredential;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.StoredPasskey;
import com.tarimatwasi.quipu.auth.application.port.out.SessionStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.UserRepositoryPort;
import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort;
import com.tarimatwasi.quipu.auth.domain.UserAccount;
import java.time.Clock;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.UUID;
import java.util.function.Supplier;
import org.jspecify.annotations.Nullable;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class PasskeyService implements PasskeyUseCase {
  private final PasskeyStorePort store;
  private final WebAuthnPort webAuthn;
  private final UserRepositoryPort users;
  private final SecurityFacts facts;
  private final SessionStorePort sessions;
  private final AuthApplicationService login;
  private final PasskeyCeremonies ceremonies;
  private final Clock clock;

  PasskeyService(
      PasskeyStorePort store,
      WebAuthnPort webAuthn,
      AccountAccess accounts,
      SessionStorePort sessions,
      AuthApplicationService login,
      PasskeyCeremonies ceremonies,
      Clock clock) {
    this.store = store;
    this.webAuthn = webAuthn;
    this.users = accounts.users();
    this.facts = accounts.facts();
    this.sessions = sessions;
    this.login = login;
    this.ceremonies = ceremonies;
    this.clock = clock;
  }

  @Override
  public Configuration configuration() {
    return new Configuration(webAuthn.enabled(), webAuthn.origin());
  }

  @Override
  public void requireOrigin(@Nullable String origin) {
    Configuration settings = configuration();
    if (!settings.enabled() || origin == null || !origin.equals(settings.origin())) {
      throw new PasskeyUnavailableException();
    }
  }

  @Override
  @Transactional(noRollbackFor = CurrentPasswordMismatchException.class)
  public Options beginRegistration(
      SessionProof session, @Nullable String currentPassword, String name) {
    requireEnabled();
    UserAccount user = fullAccount(session);
    requireEligible(user);
    if (!users.passkeyFirstOfferOpen(user.id())) {
      // Sin contraseña (null) cuenta como un intento fallido, igual que una contraseña errónea.
      login.confirmPasskeyPassword(user, Objects.requireNonNullElse(currentPassword, ""));
    }
    // Reserve the handle in the challenge; persist it only if registration succeeds.
    String handle = store.handleOf(user.id()).orElseGet(ResetCodeIssuer::newCode);
    String accountName = login.displayNameOf(user);
    String options =
        webAuthn.registrationOptions(
            handle,
            accountName == null ? handle : accountName,
            store.active(user.id()).stream().map(StoredCredential::credential).toList());
    return ceremonies.begin(
        Purpose.REGISTER,
        session.sid(),
        options,
        new Registration(user.id(), user.securityVersion(), name.strip()));
  }

  @Override
  public Passkey finishRegistration(SessionProof session, UUID ceremonyId, String credential) {
    requireEnabled();
    Ceremony ceremony =
        ceremonies.consume(
            ceremonyId, Purpose.REGISTER, session.sid(), PasskeyRegistrationException::new);
    Passkey passkey = ceremonies.commit(() -> register(session, ceremony, credential));
    ceremonies.succeeded(Purpose.REGISTER);
    return passkey;
  }

  private Passkey register(SessionProof session, Ceremony ceremony, String credential) {
    Registration registration = ceremony.registration();
    UserAccount user = fullAccount(session);
    if (registration == null
        || user.id() != registration.userId()
        || user.securityVersion() != registration.securityVersion()) {
      throw new PasskeyRegistrationException();
    }
    requireEligible(user);
    var verified =
        webAuthn
            .verifyRegistration(ceremony.options(), credential)
            .orElseThrow(
                () -> ceremonies.rejected(Purpose.REGISTER, PasskeyRegistrationException::new));
    String handle = verified.userHandle();
    Optional<String> savedHandle = store.handleOf(user.id());
    if (!savedHandle.orElse(handle).equals(handle)) {
      throw ceremonies.rejected(Purpose.REGISTER, PasskeyRegistrationException::new);
    }
    if (savedHandle.isEmpty()) {
      store.createHandle(user.id(), handle);
    }
    Passkey registered =
        describe(
            facts.registerPasskey(
                user.id(), registration.name(), verified.credential(), clock.instant()));
    users.closePasskeyFirstOffer(user.id());
    return registered;
  }

  @Override
  @Transactional
  public Options beginLogin(String browserBinding) {
    requireEnabled();
    return ceremonies.begin(Purpose.LOGIN, browserBinding, webAuthn.loginOptions(), null);
  }

  @Override
  public LoginResult finishLogin(String browserBinding, UUID ceremonyId, String credential) {
    requireEnabled();
    Ceremony ceremony =
        ceremonies.consume(ceremonyId, Purpose.LOGIN, browserBinding, PasskeyLoginException::new);
    LoginResult result = ceremonies.commit(() -> authenticate(ceremony, credential));
    ceremonies.succeeded(Purpose.LOGIN);
    return result;
  }

  private LoginResult authenticate(Ceremony ceremony, String credential) {
    Supplier<PasskeyLoginException> invalid =
        () -> ceremonies.rejected(Purpose.LOGIN, PasskeyLoginException::new);
    var assertion = webAuthn.assertion(credential).orElseThrow(invalid);
    long userId = store.active(assertion.credentialId()).orElseThrow(invalid).userId();
    UserAccount user = users.findByIdForUpdate(userId).orElseThrow(invalid);
    // Read the credential again after taking the same account lock as reset and revocation.
    var stored = store.active(assertion.credentialId()).orElseThrow(invalid);
    String handle = store.handleOf(userId).orElseThrow(invalid);
    if (stored.userId() != userId
        || !handle.equals(assertion.userHandle())
        || ineligibility(user) != null) {
      throw invalid.get();
    }
    var verified =
        webAuthn
            .verifyLogin(ceremony.options(), credential, handle, stored.credential())
            .orElseThrow(invalid);
    store.used(stored.details().id(), verified.counter(), verified.backupState(), clock.instant());
    return login.sessionOf(user, null);
  }

  @Override
  @Transactional
  public Passkeys list(SessionProof session) {
    requireEnabled();
    UserAccount user = fullAccount(session);
    Ineligibility reason = ineligibility(user);
    List<Passkey> credentials =
        store.active(user.id()).stream()
            .map(StoredCredential::details)
            .map(PasskeyService::describe)
            .toList();
    return new Passkeys(credentials, reason == null, reason);
  }

  @Override
  @Transactional(noRollbackFor = CurrentPasswordMismatchException.class)
  public void revoke(SessionProof session, UUID id, String currentPassword) {
    requireEnabled();
    UserAccount user = fullAccount(session);
    login.confirmPasskeyPassword(user, currentPassword);
    facts.revokePasskey(user.id(), id, clock.instant());
  }

  @Override
  @Transactional
  public void declineFirstOffer(SessionProof session) {
    users.closePasskeyFirstOffer(session.userId());
  }

  private static Passkey describe(StoredPasskey stored) {
    return new Passkey(stored.id(), stored.name(), stored.createdAt(), stored.lastUsedAt());
  }

  private UserAccount fullAccount(SessionProof proof) {
    UserAccount user =
        users.findByIdForUpdate(proof.userId()).orElseThrow(NoActiveSessionException::new);
    var stored =
        sessions
            .findBySidHashForUpdate(SessionStorePort.hash(proof.sid()))
            .orElseThrow(NoActiveSessionException::new);
    if (user.isDisabled()
        || user.mustChangePassword()
        || user.securityVersion() != proof.securityVersion()
        || !stored.userId().equals(user.id())
        || stored.securityVersion() != proof.securityVersion()
        || stored.temporary()
        || stored.revoked()
        || !clock.instant().isBefore(stored.absoluteExpiresAt())) {
      throw new NoActiveSessionException();
    }
    return user;
  }

  private void requireEnabled() {
    if (!configuration().enabled()) {
      throw new PasskeyUnavailableException();
    }
  }

  private void requireEligible(UserAccount user) {
    if (ineligibility(user) != null) {
      throw new PasskeyRegistrationException();
    }
  }

  private @Nullable Ineligibility ineligibility(UserAccount user) {
    if (user.isDisabled() || user.mustChangePassword() || user.isLockedAt(clock.instant())) {
      return Ineligibility.ACCOUNT_UNAVAILABLE;
    }
    if (!ResetCodeIssuer.canRecover(user)) {
      return Ineligibility.RECOVERY_REQUIRED;
    }
    return null;
  }
}
