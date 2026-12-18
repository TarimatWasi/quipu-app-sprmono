package com.tarimatwasi.quipu.auth.application.port.out;

import com.tarimatwasi.quipu.auth.application.port.out.PasskeyStorePort.Credential;
import java.util.List;
import java.util.Optional;
import org.jspecify.annotations.Nullable;

public interface WebAuthnPort {

  record VerifiedRegistration(String userHandle, Credential credential) {}

  record Assertion(String credentialId, String userHandle) {}

  record VerifiedAssertion(long counter, boolean backupState) {}

  boolean enabled();

  @Nullable String origin();

  String registrationOptions(String handle, String accountName, List<Credential> existing);

  String loginOptions();

  Optional<VerifiedRegistration> verifyRegistration(String options, String credential);

  Optional<Assertion> assertion(String credential);

  Optional<VerifiedAssertion> verifyLogin(
      String options, String credential, String handle, Credential stored);
}
