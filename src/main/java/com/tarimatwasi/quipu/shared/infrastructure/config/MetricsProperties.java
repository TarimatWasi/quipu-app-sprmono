package com.tarimatwasi.quipu.shared.infrastructure.config;

import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.boot.context.properties.bind.DefaultValue;
import org.springframework.validation.annotation.Validated;

/** TAR-336: switches only the added observation, for off/on comparisons on the same artifact. */
@ConfigurationProperties("app.metrics")
@Validated
public record MetricsProperties(@DefaultValue("true") boolean enabled) {}
