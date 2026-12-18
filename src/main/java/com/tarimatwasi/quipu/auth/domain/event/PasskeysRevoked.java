package com.tarimatwasi.quipu.auth.domain.event;

import com.tarimatwasi.quipu.shared.events.DomainEvent;
import com.tarimatwasi.quipu.shared.events.EventMetadata;
import java.util.List;
import java.util.UUID;

public record PasskeysRevoked(
    EventMetadata metadata, long userId, List<UUID> passkeyIds, boolean passwordReset)
    implements DomainEvent {

  @Override
  public String subject() {
    return "user/" + userId;
  }
}
