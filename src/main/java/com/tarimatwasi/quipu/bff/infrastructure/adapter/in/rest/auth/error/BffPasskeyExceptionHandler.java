package com.tarimatwasi.quipu.bff.infrastructure.adapter.in.rest.auth.error;

import com.tarimatwasi.quipu.auth.application.port.in.PasskeyLoginException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyRegistrationException;
import com.tarimatwasi.quipu.auth.application.port.in.PasskeyUnavailableException;
import com.tarimatwasi.quipu.bff.infrastructure.adapter.in.rest.common.error.BffErrorResponse;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

@RestControllerAdvice(basePackages = "com.tarimatwasi.quipu.bff")
public class BffPasskeyExceptionHandler {

  @ExceptionHandler(PasskeyLoginException.class)
  public ResponseEntity<BffErrorResponse> invalidLogin() {
    return error(
        HttpStatus.UNAUTHORIZED,
        "AUTH_PASSKEY_INVALID",
        "No pudimos iniciar sesión con la passkey. Vuelve a intentarlo o usa tu contraseña.");
  }

  @ExceptionHandler(PasskeyRegistrationException.class)
  public ResponseEntity<BffErrorResponse> registrationRefused() {
    return error(
        HttpStatus.FORBIDDEN,
        "AUTH_PASSKEY_REGISTRATION_REFUSED",
        "No pudimos registrar la passkey. Revisa los requisitos y vuelve a intentarlo.");
  }

  @ExceptionHandler(PasskeyUnavailableException.class)
  public ResponseEntity<BffErrorResponse> unavailable() {
    return error(
        HttpStatus.NOT_FOUND,
        "AUTH_PASSKEY_UNAVAILABLE",
        "La passkey o la operación solicitada no está disponible.");
  }

  private static ResponseEntity<BffErrorResponse> error(
      HttpStatus status, String code, String message) {
    return ResponseEntity.status(status)
        .cacheControl(CacheControl.noStore())
        .body(new BffErrorResponse(code, message));
  }
}
