package com.tarimatwasi.quipu.auth.infrastructure.config;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.DefaultValue;
import org.springframework.validation.annotation.Validated;

@Validated
@ConfigurationProperties("app.passkeys")
public record PasskeyProperties(
    @DefaultValue("false") boolean enabled, @DefaultValue("") String rpId) {}
