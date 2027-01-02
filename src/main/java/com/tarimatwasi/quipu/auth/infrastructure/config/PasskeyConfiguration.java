package com.tarimatwasi.quipu.auth.infrastructure.config;

import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort;
import com.tarimatwasi.quipu.auth.infrastructure.adapter.out.webauthn.SpringWebAuthnAdapter;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;

/**
 * The relying party of the passkeys comes from {@code app.passkeys.rp-id}, set per profile: the dev
 * domain is temporary and comes from the environment, prod is fixed, local is localhost. This
 * checks, at startup, that the RP ID is the host of the frontend origin.
 */
@Configuration(proxyBeanMethods = false)
class PasskeyConfiguration {

  private static final String PRODUCTION_RP = "quipu.tarimatwasi.com";
  private static final String LOCAL_RP = "localhost";
  private static final String LOCAL_ORIGIN = "http://localhost:4200";

  @Bean
  WebAuthnPort webAuthn(
      PasskeyProperties properties, FrontendOriginProperties frontend, Environment environment) {
    String rpId = properties.rpId();
    String origin = frontend.frontendOrigin();
    if (properties.enabled()) {
      requireConsistent(rpId, origin, environment);
    }
    return new SpringWebAuthnAdapter(rpId, properties.enabled() ? origin : null);
  }

  private static void requireConsistent(String rpId, String origin, Environment environment) {
    boolean consistent;
    if (environment.acceptsProfiles(Profiles.of("prod"))) {
      consistent = PRODUCTION_RP.equals(rpId) && origin.equals("https://" + PRODUCTION_RP);
    } else if (environment.acceptsProfiles(Profiles.of("local")) && LOCAL_RP.equals(rpId)) {
      consistent = origin.equals(LOCAL_ORIGIN);
    } else {
      consistent = !rpId.isBlank() && !LOCAL_RP.equals(rpId) && origin.equals("https://" + rpId);
    }
    if (!consistent) {
      throw new IllegalStateException(
          "app.passkeys.rp-id must be the host of the https frontend origin (prod: "
              + PRODUCTION_RP
              + "; local: localhost on "
              + LOCAL_ORIGIN
              + ")");
    }
  }
}
