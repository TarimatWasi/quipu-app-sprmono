package com.tarimatwasi.quipu.auth.infrastructure.config;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatIllegalStateException;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import org.springframework.mock.env.MockEnvironment;

class PasskeyConfigurationTest {

  private final PasskeyConfiguration configuration = new PasskeyConfiguration();

  @ParameterizedTest
  @CsvSource({"dev, quipu-dev.tarimatwasi.com", "prod, quipu.tarimatwasi.com"})
  void enablesOnlyTheExactOriginForTheEnvironment(String profile, String domain) {
    var environment = new MockEnvironment();
    environment.setActiveProfiles(profile);
    var port =
        configuration.webAuthn(
            new PasskeyProperties(true, domain),
            new FrontendOriginProperties("https://" + domain),
            environment);
    assertThat(port.enabled()).isTrue();
    assertThat(port.origin()).isEqualTo("https://" + domain);
  }

  @ParameterizedTest
  @CsvSource({
    "quipu.tarimatwasi.com, https://quipu-dev.tarimatwasi.com",
    "quipu-dev.tarimatwasi.com, https://quipu-preview.vercel.app",
    "quipu-dev.tarimatwasi.com, http://quipu-dev.tarimatwasi.com",
    "quipu-dev.tarimatwasi.com, https://quipu-dev.tarimatwasi.com:443"
  })
  void rejectsOtherRpIdsAndOriginsAtStartup(String rpId, String origin) {
    var environment = new MockEnvironment();
    environment.setActiveProfiles("dev");
    assertThatIllegalStateException()
        .isThrownBy(
            () ->
                configuration.webAuthn(
                    new PasskeyProperties(true, rpId),
                    new FrontendOriginProperties(origin),
                    environment));
  }

  @Test
  void canStartWithPasskeysOff() {
    var port =
        configuration.webAuthn(
            new PasskeyProperties(false, ""),
            new FrontendOriginProperties("http://localhost:4200"),
            new MockEnvironment());
    assertThat(port.enabled()).isFalse();
    assertThat(port.origin()).isNull();
  }
}
