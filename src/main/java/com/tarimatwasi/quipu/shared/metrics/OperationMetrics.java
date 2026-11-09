package com.tarimatwasi.quipu.shared.metrics;

import com.tarimatwasi.quipu.shared.infrastructure.config.MetricsProperties;
import io.micrometer.core.instrument.Clock;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.core.instrument.Tags;
import io.micrometer.core.instrument.Timer;
import java.util.EnumMap;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;
import org.jspecify.annotations.Nullable;
import org.springframework.stereotype.Component;

/** Finite operation labels; callers cannot supply object keys, IDs or exception messages. */
@Component
public final class OperationMetrics {

  public enum StorageOwner {
    PAYMENT,
    GUEST,
    CONTRACT
  }

  public enum StorageOperation {
    PUT,
    DELETE,
    SIGN
  }

  public enum RepositoryRead {
    FIND_BY_ID("find-by-id"),
    FIND_ALL_BY_CONTRACT("find-all-by-contract"),
    FIND_ALL_BY_CONTRACTS("find-all-by-contracts"),
    FIND_ALL_BY_STAYS("find-all-by-stays");

    private final String tag;

    RepositoryRead(String tag) {
      this.tag = tag;
    }
  }

  private record Measurement(Timer success, Timer failure) {}

  private final boolean enabled;
  private final MeterRegistry registry;
  private final Clock clock;
  private final Map<StorageOwner, Map<StorageOperation, Measurement>> storage =
      new EnumMap<>(StorageOwner.class);
  private final Map<RepositoryRead, Measurement> reads = new EnumMap<>(RepositoryRead.class);
  private final @Nullable Measurement ledger;

  public OperationMetrics(MeterRegistry registry, MetricsProperties properties) {
    this.registry = registry;
    this.clock = registry.config().clock();
    this.enabled = properties.enabled();
    // The disabled path registers no custom meters and reads no measurement clock.
    if (enabled) {
      for (StorageOwner owner : StorageOwner.values()) {
        Map<StorageOperation, Measurement> operations = new EnumMap<>(StorageOperation.class);
        for (StorageOperation operation : StorageOperation.values()) {
          operations.put(
              operation,
              measurement(
                  "quipu.storage.duration",
                  Tags.of(
                      "owner",
                      owner.name().toLowerCase(java.util.Locale.ROOT),
                      "operation",
                      operation.name().toLowerCase(java.util.Locale.ROOT))));
        }
        storage.put(owner, operations);
      }
      for (RepositoryRead read : RepositoryRead.values()) {
        reads.put(read, measurement("quipu.repository.duration", Tags.of("operation", read.tag)));
      }
    }
    ledger =
        enabled
            ? measurement("quipu.ledger.duration", Tags.of("operation", "account-status"))
            : null;
  }

  private Measurement measurement(String name, Tags tags) {
    return new Measurement(
        registry.timer(name, tags.and("result", "success")),
        registry.timer(name, tags.and("result", "failure")));
  }

  public <T> T storage(StorageOwner owner, StorageOperation operation, Supplier<T> action) {
    if (!enabled) {
      return action.get();
    }
    return measure(
        Objects.requireNonNull(Objects.requireNonNull(storage.get(owner)).get(operation)), action);
  }

  public void storage(StorageOwner owner, StorageOperation operation, Runnable action) {
    storage(
        owner,
        operation,
        () -> {
          action.run();
          return true;
        });
  }

  public <T> T repository(RepositoryRead read, Supplier<T> action) {
    if (!enabled) {
      return action.get();
    }
    return measure(Objects.requireNonNull(reads.get(read)), action);
  }

  public <T> T ledger(Supplier<T> action) {
    if (!enabled) {
      return action.get();
    }
    return measure(Objects.requireNonNull(ledger), action);
  }

  private <T> T measure(Measurement measurement, Supplier<T> action) {
    long started = clock.monotonicTime();
    boolean success = false;
    try {
      T value = action.get();
      success = true;
      return value;
    } finally {
      (success ? measurement.success() : measurement.failure())
          .record(clock.monotonicTime() - started, TimeUnit.NANOSECONDS);
    }
  }
}
