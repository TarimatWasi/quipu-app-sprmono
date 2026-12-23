package com.tarimatwasi.quipu.auth.application.service;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatExceptionOfType;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.tarimatwasi.quipu.auth.application.port.in.CurrentPasswordMismatchException;
import com.tarimatwasi.quipu.auth.application.port.in.NoActiveSessionException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyLoginException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyRegistrationException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUnavailableException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Ineligibility;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.SessionProof;
import com.tarimatwasi.quipu.auth.application.port.in.TooManyLoginAttemptsException;
import com.tarimatwasi.quipu.auth.application.port.out.AccessGrantRepositoryPort;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Ceremony;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Credential;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Purpose;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Registration;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.StoredCredential;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.StoredPasskey;
import com.tarimatwasi.quipu.auth.application.port.out.SessionStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.SessionStorePort.StoredSession;
import com.tarimatwasi.quipu.auth.application.port.out.UserRepositoryPort;
import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort;
import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort.Assertion;
import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort.VerifiedRegistration;
import com.tarimatwasi.quipu.auth.domain.DocumentType;
import com.tarimatwasi.quipu.auth.domain.Role;
import com.tarimatwasi.quipu.auth.domain.UserAccount;
import com.tarimatwasi.quipu.shared.access.GuestAccessListener;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import java.time.Clock;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;
import java.util.stream.Stream;
import org.jspecify.annotations.Nullable;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Nested;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.Arguments;
import org.junit.jupiter.params.provider.MethodSource;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.SimpleTransactionStatus;

class PasskeyServiceTest {
  private static final Instant NOW = Instant.parse("2026-12-09T12:00:00Z");
  private static final Clock CLOCK = Clock.fixed(NOW, ZoneOffset.UTC);
  private static final String ORIGIN = "https://quipu-dev.tarimatwasi.com";
  private static final String HANDLE = "handle";
  private static final UUID CEREMONY = UUID.randomUUID();
  private static final String EMAIL = "person@example.test";
  private static final long USER_ID = 42;
  private static final SessionProof SESSION = new SessionProof(USER_ID, "sid", 3);
  private static final UserAccount ACCOUNT = account("ACTIVE", false, EMAIL, null);
  private static final Credential KEY =
      new Credential("credential", "key", "attestation", 0, false, false, Set.of());
  private static final StoredPasskey STORED =
      new StoredPasskey(UUID.randomUUID(), "Equipo", NOW, null);

  private final PasskeyStorePort store = mock(PasskeyStorePort.class);
  private final SessionStorePort sessions = mock(SessionStorePort.class);
  private final UserRepositoryPort users = mock(UserRepositoryPort.class);
  private final AuthApplicationService login = mock(AuthApplicationService.class);
  private final WebAuthnPort verifier = mock(WebAuthnPort.class);
  private final SecurityFacts facts = mock(SecurityFacts.class);
  private final PasskeyService service;

  PasskeyServiceTest() {
    var manager = mock(PlatformTransactionManager.class);
    when(manager.getTransaction(any())).thenReturn(new SimpleTransactionStatus());
    var ceremonies = new PasskeyCeremonies(store, new SimpleMeterRegistry(), CLOCK, manager);
    service =
        new PasskeyService(
            store, verifier, new AccountAccess(users, facts), sessions, login, ceremonies, CLOCK);
  }

  @BeforeEach
  void aFullSessionInThePilot() {
    when(verifier.enabled()).thenReturn(true);
    when(verifier.origin()).thenReturn(ORIGIN);
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(ACCOUNT));
    when(sessions.findBySidHashForUpdate(anyString()))
        .thenReturn(Optional.of(session(USER_ID, 3, false, NOW.plusSeconds(60), null)));
  }

  @Test
  void availabilityRequiresAnEnabledExactOrigin() {
    service.requireOrigin(ORIGIN);
    assertThatExceptionOfType(PasskeyUnavailableException.class)
        .isThrownBy(() -> service.requireOrigin(null));
    assertThatExceptionOfType(PasskeyUnavailableException.class)
        .isThrownBy(() -> service.requireOrigin("https://quipu-preview.example.test"));
    when(verifier.enabled()).thenReturn(false);
    assertThatExceptionOfType(PasskeyUnavailableException.class)
        .isThrownBy(() -> service.requireOrigin(ORIGIN));
    assertThatExceptionOfType(PasskeyUnavailableException.class)
        .isThrownBy(() -> service.list(SESSION));
  }

  @ParameterizedTest
  @MethodSource("incorrectSessions")
  void checksCurrentAccountAndStoredSessionUnderTheLock(UserAccount user, StoredSession stored) {
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(user));
    when(sessions.findBySidHashForUpdate(anyString())).thenReturn(Optional.of(stored));

    assertThatExceptionOfType(NoActiveSessionException.class)
        .isThrownBy(() -> service.list(SESSION));
  }

  private static Stream<Arguments> incorrectSessions() {
    Instant expires = NOW.plusSeconds(60);
    var active = session(USER_ID, 3, false, expires, null);
    return Stream.of(
        Arguments.of(account("INACTIVE", false, EMAIL, null), active),
        Arguments.of(account("ACTIVE", true, EMAIL, null), active),
        Arguments.of(ACCOUNT, session(7, 3, false, expires, null)),
        Arguments.of(ACCOUNT, session(USER_ID, 2, false, expires, null)),
        Arguments.of(ACCOUNT, session(USER_ID, 3, true, expires, null)),
        Arguments.of(ACCOUNT, session(USER_ID, 3, false, expires, NOW)),
        Arguments.of(ACCOUNT, session(USER_ID, 3, false, NOW, null)));
  }

  @Test
  void aPreviouslyIssuedAccessTokenCannotManagePasskeysAfterTheVersionChanges() {
    assertThatExceptionOfType(NoActiveSessionException.class)
        .isThrownBy(() -> service.list(new SessionProof(USER_ID, "sid", 2)));
  }

  @Test
  void reportsRecoveryAndLockEligibilityForAnExistingFullSession() {
    when(users.findByIdForUpdate(USER_ID))
        .thenReturn(Optional.of(account("ACTIVE", false, "", null)));
    assertThat(service.list(SESSION).reason()).isEqualTo(Ineligibility.RECOVERY_REQUIRED);
    when(users.findByIdForUpdate(USER_ID))
        .thenReturn(Optional.of(account("ACTIVE", false, EMAIL, NOW.plusSeconds(1))));
    assertThat(service.list(SESSION).reason()).isEqualTo(Ineligibility.ACCOUNT_UNAVAILABLE);
  }

  @Test
  void startsRegistrationEvenIfThereIsNoDisplayName() {
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(ACCOUNT));
    when(store.handleOf(USER_ID)).thenReturn(Optional.of(HANDLE));
    when(verifier.registrationOptions(HANDLE, HANDLE, List.of())).thenReturn("{}");

    assertThat(service.beginRegistration(SESSION, "password", "Equipo").publicKey())
        .isEqualTo("{}");
    verify(verifier).registrationOptions(HANDLE, HANDLE, List.of());
  }

  @Test
  void theFirstOfferAfterActivationRegistersWithoutTheCurrentPassword() {
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(ACCOUNT));
    when(users.passkeyFirstOfferOpen(USER_ID)).thenReturn(true);
    when(store.handleOf(USER_ID)).thenReturn(Optional.of(HANDLE));
    when(verifier.registrationOptions(HANDLE, HANDLE, List.of())).thenReturn("{}");

    service.beginRegistration(SESSION, "no-es-la-clave", "Equipo");
    verify(login, never()).confirmPasskeyPassword(any(), any());
  }

  @Test
  void everyLaterRegistrationAsksForTheCurrentPassword() {
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(ACCOUNT));
    when(users.passkeyFirstOfferOpen(USER_ID)).thenReturn(false);
    when(store.handleOf(USER_ID)).thenReturn(Optional.of(HANDLE));
    when(verifier.registrationOptions(HANDLE, HANDLE, List.of())).thenReturn("{}");

    service.beginRegistration(SESSION, "no-es-la-clave", "Equipo");
    verify(login).confirmPasskeyPassword(ACCOUNT, "no-es-la-clave");
  }

  @Test
  void theFirstOfferDoesNotNeedThePasswordAtAll() {
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(ACCOUNT));
    when(users.passkeyFirstOfferOpen(USER_ID)).thenReturn(true);
    when(store.handleOf(USER_ID)).thenReturn(Optional.of(HANDLE));
    when(verifier.registrationOptions(HANDLE, HANDLE, List.of())).thenReturn("{}");

    service.beginRegistration(SESSION, null, "Equipo");
    verify(login, never()).confirmPasskeyPassword(any(), any());
  }

  @Test
  void aMissingPasswordIsAWrongPasswordOnceTheOfferIsClosed() {
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(ACCOUNT));
    when(users.passkeyFirstOfferOpen(USER_ID)).thenReturn(false);

    service.beginRegistration(SESSION, null, "Equipo");
    verify(login).confirmPasskeyPassword(ACCOUNT, "");
  }

  @Test
  void decliningTheFirstOfferClosesIt() {
    service.declineFirstOffer(SESSION);

    verify(users).closePasskeyFirstOffer(USER_ID);
  }

  @Test
  void registrationRejectsAnInvalidProofAnIncorrectOwnerAndAChangedHandle() {
    consume(Purpose.REGISTER, null);
    assertThatExceptionOfType(PasskeyRegistrationException.class)
        .isThrownBy(() -> service.finishRegistration(SESSION, CEREMONY, "{}"));
    consume(Purpose.REGISTER, new Registration(7, 3, "Equipo"));
    assertThatExceptionOfType(PasskeyRegistrationException.class)
        .isThrownBy(() -> service.finishRegistration(SESSION, CEREMONY, "{}"));
    consume(Purpose.REGISTER, new Registration(USER_ID, 3, "Equipo"));
    assertThatExceptionOfType(PasskeyRegistrationException.class)
        .isThrownBy(() -> service.finishRegistration(SESSION, CEREMONY, "{}"));
    when(verifier.verifyRegistration("{}", "{}"))
        .thenReturn(Optional.of(new VerifiedRegistration(HANDLE, KEY)));
    when(store.handleOf(USER_ID)).thenReturn(Optional.of("new-handle"));
    assertThatExceptionOfType(PasskeyRegistrationException.class)
        .isThrownBy(() -> service.finishRegistration(SESSION, CEREMONY, "{}"));
    when(store.handleOf(USER_ID)).thenReturn(Optional.of(HANDLE));
    when(facts.registerPasskey(USER_ID, "Equipo", KEY, NOW)).thenReturn(STORED);
    assertThat(service.finishRegistration(SESSION, CEREMONY, "{}").id()).isEqualTo(STORED.id());
  }

  @ParameterizedTest
  @MethodSource("unavailableAccounts")
  void passkeyLoginRefusesAnUnavailableAccount(UserAccount user) {
    loginProof(USER_ID, HANDLE);
    when(users.findByIdForUpdate(USER_ID)).thenReturn(Optional.of(user));

    assertThatExceptionOfType(PasskeyLoginException.class)
        .isThrownBy(() -> service.finishLogin("browser", CEREMONY, "{}"));
  }

  private static Stream<UserAccount> unavailableAccounts() {
    return Stream.of(
        account("INACTIVE", false, EMAIL, null),
        account("ACTIVE", true, EMAIL, null),
        account("ACTIVE", false, EMAIL, NOW.plusSeconds(1)));
  }

  @Test
  void checksOwnershipAndUserHandleAgainAfterTakingTheLock() {
    loginProof(7, HANDLE);
    assertThatExceptionOfType(PasskeyLoginException.class)
        .isThrownBy(() -> service.finishLogin("browser", CEREMONY, "{}"));
    loginProof(USER_ID, "wrong-handle");
    assertThatExceptionOfType(PasskeyLoginException.class)
        .isThrownBy(() -> service.finishLogin("browser", CEREMONY, "{}"));
  }

  private void loginProof(long refreshedOwner, String handle) {
    consume(Purpose.LOGIN, null);
    when(verifier.assertion("{}"))
        .thenReturn(Optional.of(new Assertion(KEY.credentialId(), handle)));
    when(store.active(KEY.credentialId()))
        .thenReturn(Optional.of(new StoredCredential(STORED, USER_ID, KEY)))
        .thenReturn(Optional.of(new StoredCredential(STORED, refreshedOwner, KEY)));
    when(store.handleOf(USER_ID)).thenReturn(Optional.of(HANDLE));
  }

  private void consume(Purpose purpose, @Nullable Registration registration) {
    when(store.consume(eq(CEREMONY), eq(purpose), anyString()))
        .thenReturn(
            Optional.of(
                new Ceremony(
                    CEREMONY, purpose, "binding", "{}", NOW.plusSeconds(60), registration)));
  }

  private static UserAccount account(
      String status, boolean pending, String email, @Nullable Instant locked) {
    return new UserAccount(
        USER_ID,
        email,
        DocumentType.DNI,
        "11223344",
        "hashed",
        Role.ADMIN,
        null,
        pending,
        status,
        0,
        locked,
        null,
        3L);
  }

  private static StoredSession session(
      long user, long version, boolean temporary, Instant expiry, @Nullable Instant revoked) {
    return new StoredSession(
        1L, user, SessionStorePort.hash("sid"), version, temporary, expiry, NOW, revoked);
  }

  /** The password a passkey change asks for shares the login's attempt limit and account lock. */
  @Nested
  class PasswordConfirmation {
    private final PasswordEncoder passwords = mock(PasswordEncoder.class);

    @Test
    void rateLimitsPasswordConfirmationPerAccount() {
      var confirming = confirming(17L);
      assertThatExceptionOfType(TooManyLoginAttemptsException.class)
          .isThrownBy(() -> confirming.confirmPasskeyPassword(lockedUntil(null), "current"));
    }

    @Test
    void confirmationCannotBypassTheAccountLock() {
      var confirming = confirming(0L);
      var locked = lockedUntil(NOW.plusSeconds(60));
      assertThatExceptionOfType(CurrentPasswordMismatchException.class)
          .isThrownBy(() -> confirming.confirmPasskeyPassword(locked, "current"));

      when(passwords.matches("current", "encoded")).thenReturn(true);
      var expiredLock = lockedUntil(NOW.minusSeconds(60));
      confirming.confirmPasskeyPassword(expiredLock, "current");
      verify(users).clearFailedLogins(expiredLock.id());
    }

    private AuthApplicationService confirming(long wait) {
      return new AuthApplicationService(
          new AccountAccess(users, facts),
          passwords,
          mock(SessionService.class),
          (type, number) -> wait,
          mock(AccessGrantRepositoryPort.class),
          mock(GuestAccessListener.class),
          CLOCK);
    }

    private static UserAccount lockedUntil(@Nullable Instant lockUntil) {
      return new UserAccount(
          USER_ID,
          EMAIL,
          DocumentType.DNI,
          "11223344",
          "encoded",
          Role.ADMIN,
          null,
          false,
          "ACTIVE",
          0,
          lockUntil,
          null,
          0L);
    }
  }
}
