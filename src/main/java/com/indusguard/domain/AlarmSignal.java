package com.indusguard.domain;

import java.math.BigDecimal;
import java.time.Instant;

/** Kafka 接入标准告警事件（M1 → M2） */
public record AlarmSignal(
        String eventId,
        String deviceCode,
        String alarmCode,
        AlarmLevel alarmLevel,
        String metricName,
        BigDecimal metricValue,
        BigDecimal thresholdValue,
        Instant occurredAt
) {
}
