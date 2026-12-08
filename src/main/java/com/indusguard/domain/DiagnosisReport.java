package com.indusguard.domain;

/** LLM 强类型结构化输出契约（ADR-0002：LLM 零写权限） */
public record DiagnosisReport(
        String faultSummary,
        String aiRootCause,
        String sopReference,
        ConfidenceLevel confidenceLevel,
        String suggestedPartCode,
        AlarmLevel suggestedPriority,
        String reasoningSummary
) {
}
