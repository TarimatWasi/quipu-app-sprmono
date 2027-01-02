package com.tarimatwasi.quipu.auth.application.service;

import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUseCase.Options;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Ceremony;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Purpose;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Registration;
import com.tarimatwasi.quipu.shared.hashing.Sha256;
import io.micrometer.core.instrument.MeterRegistry;
import java.time.Clock;
import java.time.Duration;
import java.util.Objects;
import java.util.UUID;
import java.util.function.Supplier;
import org.jspecify.annotations.Nullable;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

/** Manages the lifetime of challenges independently from changes to accounts and credentials. */
@Service
class PasskeyCeremonies {
  private static final Duration VALIDITY = Duration.ofMinutes(5);
  private final PasskeyStorePort store;
  private final MeterRegistry meters;
  private final Clock clock;
  private final TransactionTemplate transactions;

  PasskeyCeremonies(
      PasskeyStorePort store,
      MeterRegistry meters,
      Clock clock,
      PlatformTransactionManager transactionManager) {
    this.store = store;
    this.meters = meters;
    this.clock = clock;
    this.transactions = new TransactionTemplate(transactionManager);
    this.transactions.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
  }

  Options begin(
      Purpose purpose, String binding, String options, @Nullable Registration registration) {
    UUID id = UUID.randomUUID();
    store.save(
        new Ceremony(
            id,
            purpose,
            Sha256.hex(binding),
            options,
            clock.instant().plus(VALIDITY),
            registration));
    return new Options(id, options);
  }

  Ceremony consume(
      UUID id, Purpose purpose, String binding, Supplier<? extends RuntimeException> failure) {
    // Commit consumption before checking the proof or opening a session, even on failure.
    var consumed = commit(() -> store.consume(id, purpose, Sha256.hex(binding)));
    Ceremony ceremony =
        consumed.orElseThrow(
            () -> {
              count(purpose, "challenge_unavailable");
              return failure.get();
            });
    if (!clock.instant().isBefore(ceremony.expiresAt())) {
      count(purpose, "expired");
      throw failure.get();
    }
    return ceremony;
  }

  <T> T commit(Supplier<T> action) {
    return Objects.requireNonNull(transactions.execute(status -> action.get()));
  }

  <T extends RuntimeException> T rejected(Purpose purpose, Supplier<T> failure) {
    count(purpose, "validation_failed");
    return failure.get();
  }

  void succeeded(Purpose purpose) {
    count(purpose, "success");
  }

  private void count(Purpose purpose, String outcome) {
    meters
        .counter("auth.passkey.verification", "ceremony", purpose.name(), "outcome", outcome)
        .increment();
  }
}
