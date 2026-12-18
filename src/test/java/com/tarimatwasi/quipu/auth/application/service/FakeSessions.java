package com.tarimatwasi.quipu.auth.application.service;

import com.tarimatwasi.quipu.auth.application.port.out.AdministratorStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort;
import com.tarimatwasi.quipu.auth.application.port.out.SessionTokenPort;
import com.tarimatwasi.quipu.auth.application.port.out.UserRepositoryPort;
import com.tarimatwasi.quipu.support.InMemorySessionStore;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.Optional;
import java.util.function.UnaryOperator;
import org.mockito.Mockito;

/** TAR-228: fake session tokens that name what they carry, and real sessions stored in memory. */
final class FakeSessions {

  private FakeSessions() {}

  /** Tokens whose value tells the test how they were issued. */
  static SessionTokenPort tokens(UnaryOperator<String> issue) {
    return new SessionTokenPort() {
      @Override
      public String issue(String userId) {
        return issue.apply(userId);
      }

      @Override
      public String renew(String userId, String sessionId) {
        return "renewed:" + sessionId + ":" + issue.apply(userId);
      }

      @Override
      public String issueTemporary(
          String userId, String sessionId, Long grantId, Instant expiresAt) {
        return "temporary:" + grantId + ":" + expiresAt + ":" + issue.apply(userId);
      }

      @Override
      public Optional<String> sessionIdOf(String accessToken) {
        return Optional.empty();
      }
    };
  }

  /** The real sessions over those tokens, with the lifetimes decided on 2026-11-09. */
  static SessionService over(SessionTokenPort tokens, UserRepositoryPort users, Clock clock) {
    InMemorySessionStore store = new InMemorySessionStore();
    return new SessionService(
        store,
        tokens,
        users,
        new SessionPolicy(Duration.ofDays(7), Duration.ofDays(30), Duration.ofSeconds(30)),
        clock,
        new SecurityFacts(
            store,
            users,
            Mockito.mock(AdministratorStorePort.class),
            Mockito.mock(PasskeyStorePort.class)));
  }
}
