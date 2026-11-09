package com.tarimatwasi.quipu.payment.infrastructure.adapter.out.metrics;

import com.tarimatwasi.quipu.payment.application.port.out.LedgerMetricsPort;
import com.tarimatwasi.quipu.payment.domain.CreditLedger;
import com.tarimatwasi.quipu.shared.metrics.OperationMetrics;
import java.util.function.Supplier;
import org.springframework.stereotype.Component;

@Component
public class LedgerMetricsAdapter implements LedgerMetricsPort {
  private final OperationMetrics metrics;

  public LedgerMetricsAdapter(OperationMetrics metrics) {
    this.metrics = metrics;
  }

  @Override
  public CreditLedger measure(Supplier<CreditLedger> calculation) {
    return metrics.ledger(calculation);
  }
}
