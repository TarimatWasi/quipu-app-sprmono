package com.tarimatwasi.quipu.shared.metrics;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.tarimatwasi.quipu.shared.infrastructure.config.MetricsProperties;
import io.micrometer.core.instrument.MockClock;
import io.micrometer.core.instrument.simple.SimpleConfig;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import java.time.Duration;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.jupiter.api.Test;

class OperationMetricsTest {
  @Test
  void aLogicalCallRecordsItsDurationOnceAndPreservesItsValue() {
    var clock = new MockClock();
    var registry = new SimpleMeterRegistry(SimpleConfig.DEFAULT, clock);
    try {
      var metrics = new OperationMetrics(registry, new MetricsProperties(true));
      Object result = new Object();
      assertThat(
              metrics.storage(
                  OperationMetrics.StorageOwner.PAYMENT,
                  OperationMetrics.StorageOperation.PUT,
                  () -> {
                    clock.add(Duration.ofMillis(12));
                    return result;
                  }))
          .isSameAs(result);
      var timer =
          registry
              .get("quipu.storage.duration")
              .tags("owner", "payment", "operation", "put", "result", "success")
              .timer();
      assertThat(timer.count()).isOne();
      assertThat(timer.totalTime(TimeUnit.MILLISECONDS)).isEqualTo(12);
      assertThat(registry.getMeters()).hasSize(28);
    } finally {
      registry.close();
    }
  }

  @Test
  void aFailedCallPreservesTheExceptionAndDoesNotTagItsMessage() {
    var registry = new SimpleMeterRegistry();
    try {
      var metrics = new OperationMetrics(registry, new MetricsProperties(true));
      var failure = new IllegalStateException("secret-object-key-person@example.test");
      assertThatThrownBy(
              () ->
                  metrics.storage(
                      OperationMetrics.StorageOwner.GUEST,
                      OperationMetrics.StorageOperation.SIGN,
                      () -> {
                        throw failure;
                      }))
          .isSameAs(failure);
      assertThat(
              registry
                  .get("quipu.storage.duration")
                  .tags("owner", "guest", "operation", "sign", "result", "failure")
                  .timer()
                  .count())
          .isOne();
      assertThat(registry.getMeters())
          .allSatisfy(
              m ->
                  assertThat(m.getId().getTags().toString())
                      .doesNotContain("secret-object", "example.test"));
    } finally {
      registry.close();
    }
  }

  @Test
  void disabledObservationRunsTheActionOnceAndRegistersNothing() {
    var registry = new SimpleMeterRegistry();
    try {
      var metrics = new OperationMetrics(registry, new MetricsProperties(false));
      var calls = new AtomicInteger();
      assertThat(
              metrics.repository(
                  OperationMetrics.RepositoryRead.FIND_BY_ID, calls::incrementAndGet))
          .isOne();
      assertThat(metrics.ledger(calls::incrementAndGet)).isEqualTo(2);
      metrics.storage(
          OperationMetrics.StorageOwner.CONTRACT,
          OperationMetrics.StorageOperation.DELETE,
          (Runnable) calls::incrementAndGet);
      assertThat(calls.get()).isEqualTo(3);
      assertThat(registry.getMeters()).isEmpty();
    } finally {
      registry.close();
    }
  }
}
