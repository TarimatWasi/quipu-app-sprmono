package com.tarimatwasi.quipu.auth.infrastructure.config;

import com.tarimatwasi.quipu.auth.application.port.out.WebAuthnPort;
import com.tarimatwasi.quipu.auth.infrastructure.adapter.out.webauthn.SpringWebAuthnAdapter;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.env.Environment;
import org.springframework.core.env.Profiles;

@Configuration(proxyBeanMethods = false)
class PasskeyConfiguration {

  private static final String DEVELOPMENT_RP = "quipu-dev.tarimatwasi.com";
  private static final String PRODUCTION_RP = "quipu.tarimatwasi.com";

  @Bean
  WebAuthnPort webAuthn(
      PasskeyProperties properties, FrontendOriginProperties frontend, Environment environment) {
    String expected =
        environment.acceptsProfiles(Profiles.of("prod")) ? PRODUCTION_RP : DEVELOPMENT_RP;
    String origin = frontend.frontendOrigin();
    if (properties.enabled()
        && (!expected.equals(properties.rpId()) || !origin.equals("https://" + expected))) {
      throw new IllegalStateException(
          "app.passkeys requires the exact Quipu RP ID and HTTPS origin");
    }
    return new SpringWebAuthnAdapter(expected, properties.enabled() ? origin : null);
  }
}
