package com.tarimatwasi.quipu.payment.application.port.out;

import com.tarimatwasi.quipu.payment.domain.CreditLedger;
import java.util.function.Supplier;

/** Observes only the calculation; repository reads happen before invoking this port. */
@FunctionalInterface
public interface LedgerMetricsPort {
  CreditLedger measure(Supplier<CreditLedger> calculation);
}
