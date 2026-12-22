package com.tarimatwasi.quipu.auth.domain.event;

import com.tarimatwasi.quipu.shared.events.DomainEvent;
import com.tarimatwasi.quipu.shared.events.EventMetadata;
import java.util.UUID;

public record PasskeyRegistered(EventMetadata metadata, long userId, UUID passkeyId)
    implements DomainEvent {

  @Override
  public String subject() {
    return "user/" + userId;
  }
}
