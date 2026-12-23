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
  @CsvSource({
    "dev, quipu-dev.tarimatwasi.com",
    "dev, quipu-nuevo.tarimatwasi.com",
    "prod, quipu.tarimatwasi.com"
  })
  void enablesTheRpIdThatIsTheHostOfTheHttpsOrigin(String profile, String domain) {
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

  @Test
  void localEnablesLocalhostOnThePortOfTheFrontend() {
    var environment = new MockEnvironment();
    environment.setActiveProfiles("local");
    var port =
        configuration.webAuthn(
            new PasskeyProperties(true, "localhost"),
            new FrontendOriginProperties("http://localhost:4200"),
            environment);
    assertThat(port.enabled()).isTrue();
    assertThat(port.origin()).isEqualTo("http://localhost:4200");
  }

  @ParameterizedTest
  @CsvSource({
    "dev, quipu.tarimatwasi.com, https://quipu-dev.tarimatwasi.com",
    "dev, quipu-dev.tarimatwasi.com, https://quipu-preview.vercel.app",
    "dev, quipu-dev.tarimatwasi.com, http://quipu-dev.tarimatwasi.com",
    "dev, quipu-dev.tarimatwasi.com, https://quipu-dev.tarimatwasi.com:443",
    "dev, '', https://quipu-dev.tarimatwasi.com",
    "dev, localhost, https://localhost",
    "prod, quipu-dev.tarimatwasi.com, https://quipu-dev.tarimatwasi.com",
    "prod, quipu.tarimatwasi.com, http://quipu.tarimatwasi.com",
    "local, localhost, http://127.0.0.1:4200"
  })
  void rejectsAnRpIdThatIsNotTheHostOfTheOriginAtStartup(
      String profile, String rpId, String origin) {
    var environment = new MockEnvironment();
    environment.setActiveProfiles(profile);
    assertThatIllegalStateException()
        .isThrownBy(
            () ->
                configuration.webAuthn(
                    new PasskeyProperties(true, rpId),
                    new FrontendOriginProperties(origin),
                    environment));
  }

  @Test
  void localAcceptsAnRpIdThatIsTheHostOfItsOrigin() {
    var environment = new MockEnvironment();
    environment.setActiveProfiles("local");
    var port =
        configuration.webAuthn(
            new PasskeyProperties(true, "quipu-dev.tarimatwasi.com"),
            new FrontendOriginProperties("https://quipu-dev.tarimatwasi.com"),
            environment);
    assertThat(port.enabled()).isTrue();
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
