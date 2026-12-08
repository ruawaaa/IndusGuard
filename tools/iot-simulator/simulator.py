#!/usr/bin/env python3
"""
IndusGuard M1 Edge PLC Alarm Simulator (iot-simulator)

Simulates an edge collector unpacking PLC status/control/alarm-code arrays and
desensitized lithium-ion battery line telemetry into standardized AlarmSignal
JSON messages pushed to Kafka topic `iot-device-alarm` partitioned by `deviceCode`.
"""

from __future__ import annotations

import argparse
import json
import random
import sys
import time
import uuid
from datetime import datetime, timezone
from typing import Any


def utc_now_iso() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def build_event(
    *,
    device_code: str,
    alarm_code: str,
    alarm_level: str,
    metric_name: str,
    metric_value: float,
    threshold_value: float,
    metric_snapshot: dict[str, Any],
    prefix: str = "EVT",
) -> dict[str, Any]:
    return {
        "eventId": f"{prefix}-{uuid.uuid4().hex[:12].upper()}",
        "deviceCode": device_code,
        "alarmCode": alarm_code,
        "alarmLevel": alarm_level,
        "metricName": metric_name,
        "metricValue": round(metric_value, 4),
        "thresholdValue": round(threshold_value, 4),
        "occurredAt": utc_now_iso(),
        "metricSnapshot": metric_snapshot,
    }


def make_coat_temp_event(rng: random.Random) -> dict[str, Any]:
    temp = rng.uniform(148.0, 154.5)
    return build_event(
        device_code="EQ-COAT-01",
        alarm_code="ALM_TEMP_204",
        alarm_level="P1",
        metric_name="oven_zone_temp_c",
        metric_value=temp,
        threshold_value=145.0,
        metric_snapshot={
            "equipment_status": 2,
            "equipment_light": 1,
            "equipment_control": 2,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_TEMP_204"],
            "web_set_speed_m_min": 45.0,
            "web_actual_speed_m_min": 0.0,
            "oven_zone_temp_c": round(temp, 2),
            "die_temp_c": round(rng.uniform(41.5, 43.2), 2),
            "three_phase_current_imbalance_pct": round(rng.uniform(17.5, 22.0), 2),
            "pid_output_pct": 0.0,
        },
        prefix="COAT-P1",
    )


def make_coat_spike_event(rng: random.Random) -> dict[str, Any]:
    val = rng.uniform(101.0, 103.5)
    return build_event(
        device_code="EQ-COAT-01",
        alarm_code="ALM_SENSOR_301",
        alarm_level="P3",
        metric_name="aux_sensor_drift_mv",
        metric_value=val,
        threshold_value=100.0,
        metric_snapshot={
            "equipment_status": 1,
            "equipment_light": 3,
            "equipment_control": 1,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_SENSOR_301"],
            "web_actual_speed_m_min": 45.0,
            "aux_sensor_drift_mv": round(val, 2),
        },
        prefix="SPIKE-P3",
    )


def make_stack_servo_event(rng: random.Random) -> dict[str, Any]:
    current_pct = rng.uniform(185.0, 212.0)
    return build_event(
        device_code="EQ-STACK-02",
        alarm_code="ALM_SERVO_042",
        alarm_level="P1",
        metric_name="servo_current_pct",
        metric_value=current_pct,
        threshold_value=180.0,
        metric_snapshot={
            "equipment_status": 2,
            "equipment_light": 1,
            "equipment_control": 2,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_SERVO_042"],
            "servo_current_pct": round(current_pct, 2),
            "web_tension_n": round(rng.uniform(21.2, 23.0), 2),
            "hot_press_temp_c": round(rng.uniform(84.2, 85.8), 2),
            "alignment_offset_mm": round(rng.uniform(0.04, 0.09), 3),
        },
        prefix="STACK-P1",
    )


def make_unknown_code_event(rng: random.Random) -> dict[str, Any]:
    val = rng.uniform(910.0, 960.0)
    return build_event(
        device_code="EQ-COAT-01",
        alarm_code="ALM_NEW_999",
        alarm_level="P1",
        metric_name="unknown_controller_diag_code",
        metric_value=val,
        threshold_value=500.0,
        metric_snapshot={
            "equipment_status": 2,
            "equipment_light": 1,
            "equipment_control": 2,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_NEW_999"],
            "web_actual_speed_m_min": 0.0,
        },
        prefix="UNK-P1",
    )


def make_wear_part_event(rng: random.Random) -> dict[str, Any]:
    used_m = rng.uniform(48050.0, 48950.0)
    return build_event(
        device_code="EQ-COAT-01",
        alarm_code="ALM_WEAR_501",
        alarm_level="P3",
        metric_name="wear_part_used_life_m",
        metric_value=used_m,
        threshold_value=47500.0,
        metric_snapshot={
            "equipment_status": 1,
            "equipment_light": 2,
            "equipment_control": 1,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_WEAR_501"],
            "wear_part_enabled": True,
            "wear_part_code": "PT-BLADE-650",
            "wear_part_expected_life_m": 50000.0,
            "wear_part_used_life_m": round(used_m, 1),
        },
        prefix="WEAR-P3",
    )


def make_form_therm_event(rng: random.Random) -> dict[str, Any]:
    temp = rng.uniform(54.0, 61.5)
    return build_event(
        device_code="EQ-FORM-03",
        alarm_code="ALM_THERM_301",
        alarm_level="P1",
        metric_name="channel_temp_c",
        metric_value=temp,
        threshold_value=52.0,
        metric_snapshot={
            "equipment_status": 2,
            "equipment_light": 1,
            "equipment_control": 2,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_THERM_301"],
            "channel_id": 12,
            "channel_temp_c": round(temp, 2),
            "clamp_pressure_kpa": round(rng.uniform(246.0, 253.0), 1),
            "smoke_temp_interlock": 1,
        },
        prefix="FORM-P1",
    )


def make_nmp_vfd_event(rng: random.Random) -> dict[str, Any]:
    amp = rng.uniform(33.5, 38.0)
    return build_event(
        device_code="EQ-NMP-04",
        alarm_code="ALM_VFD_102",
        alarm_level="P1",
        metric_name="vfd_current_a",
        metric_value=amp,
        threshold_value=32.0,
        metric_snapshot={
            "equipment_status": 2,
            "equipment_light": 1,
            "equipment_control": 2,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_VFD_102"],
            "vfd_current_a": round(amp, 2),
            "duct_diff_pressure_pa": round(rng.uniform(18.0, 42.0), 1),
            "condenser_temp_c": round(rng.uniform(10.0, 12.2), 2),
            "exhaust_nmp_ppm": round(rng.uniform(320.0, 480.0), 1),
        },
        prefix="NMP-P1",
    )


def make_nmp_diffp_event(rng: random.Random) -> dict[str, Any]:
    pa = rng.uniform(75.0, 112.0)
    return build_event(
        device_code="EQ-NMP-04",
        alarm_code="ALM_DIFFP_118",
        alarm_level="P2",
        metric_name="duct_diff_pressure_pa",
        metric_value=pa,
        threshold_value=120.0,
        metric_snapshot={
            "equipment_status": 1,
            "equipment_light": 2,
            "equipment_control": 1,
            "alarm_trigger": True,
            "alarm_codes": ["ALM_DIFFP_118"],
            "duct_diff_pressure_pa": round(pa, 1),
            "vfd_current_a": round(rng.uniform(19.0, 21.5), 2),
        },
        prefix="NMP-P2",
    )


def generate_scenario_events(scenario: str, seed: int = 42) -> list[dict[str, Any]]:
    rng = random.Random(seed)
    if scenario == "A":
        return [make_coat_temp_event(rng) for _ in range(100)]
    if scenario == "B":
        return [make_coat_spike_event(rng)]
    if scenario == "C":
        return [make_stack_servo_event(rng) for _ in range(3)]
    if scenario == "D":
        return [make_unknown_code_event(rng)]
    if scenario == "wear":
        return [make_wear_part_event(rng) for _ in range(3)]
    if scenario == "storm-500":
        events: list[dict[str, Any]] = []
        # 4 P1 storms + 1 sustained P2 + 1 unknown P1 + 1 wear P3 + isolated P3 spikes = 500 events
        events.extend(make_coat_temp_event(rng) for _ in range(180))
        events.extend(make_stack_servo_event(rng) for _ in range(110))
        events.extend(make_form_therm_event(rng) for _ in range(90))
        events.extend(make_nmp_vfd_event(rng) for _ in range(80))
        events.extend(make_nmp_diffp_event(rng) for _ in range(15))
        events.extend(make_wear_part_event(rng) for _ in range(4))
        events.extend(make_unknown_code_event(rng) for _ in range(5))
        # 16 isolated P3 spikes across unique transient codes (each < 3 times -> filtered)
        for i in range(16):
            ev = make_coat_spike_event(rng)
            ev["alarmCode"] = f"ALM_SPIKE_{300 + i}"
            ev["metricSnapshot"]["alarm_codes"] = [ev["alarmCode"]]
            events.append(ev)
        rng.shuffle(events)
        return events
    raise ValueError(f"Unsupported scenario: {scenario}")


def main() -> int:
    parser = argparse.ArgumentParser(description="IndusGuard M1 Edge IoT Alarm Simulator")
    parser.add_argument(
        "--scenario",
        required=True,
        choices=["A", "B", "C", "D", "wear", "storm-500"],
        help="Scenario: A(100x P1 storm), B(1x P3 spike), C(3x P1 backorder), D(1x unknown code), wear(3x P3 wear-part), storm-500(500 mixed)",
    )
    parser.add_argument("--bootstrap", default="localhost:9092", help="Kafka bootstrap servers")
    parser.add_argument("--topic", default="iot-device-alarm", help="Target Kafka topic")
    parser.add_argument("--interval-ms", type=int, default=0, help="Delay between messages in milliseconds")
    parser.add_argument("--seed", type=int, default=42, help="Random seed for reproducible simulation")
    parser.add_argument("--dry-run", action="store_true", help="Print sample events without connecting to Kafka")
    args = parser.parse_args()

    events = generate_scenario_events(args.scenario, seed=args.seed)

    if args.dry_run:
        print(f"[DRY-RUN] scenario={args.scenario} total_events={len(events)} topic={args.topic}")
        for idx, ev in enumerate(events[:3], start=1):
            print(f"--- sample #{idx} (key={ev['deviceCode']}) ---")
            print(json.dumps(ev, ensure_ascii=False, indent=2))
        return 0

    try:
        from kafka import KafkaProducer
    except ImportError as exc:
        print(
            "ERROR: kafka-python-ng is not installed. Run: pip install -r tools/iot-simulator/requirements.txt",
            file=sys.stderr,
        )
        raise SystemExit(2) from exc

    producer = KafkaProducer(
        bootstrap_servers=args.bootstrap,
        key_serializer=lambda k: k.encode("utf-8"),
        value_serializer=lambda v: json.dumps(v, ensure_ascii=False).encode("utf-8"),
        acks="all",
        retries=5,
        retry_backoff_ms=200,
        linger_ms=5,
    )

    partitions_seen: dict[str, set[int]] = {}
    start_ts = time.perf_counter()
    try:
        for ev in events:
            future = producer.send(args.topic, key=ev["deviceCode"], value=ev)
            record_md = future.get(timeout=10)
            partitions_seen.setdefault(ev["deviceCode"], set()).add(record_md.partition)
            if args.interval_ms > 0:
                time.sleep(args.interval_ms / 1000.0)
        producer.flush()
    finally:
        producer.close()

    elapsed_ms = (time.perf_counter() - start_ts) * 1000.0
    print(
        f"[SENT] scenario={args.scenario} count={len(events)} topic={args.topic} "
        f"elapsed_ms={elapsed_ms:.1f} partitions_by_device={ {k: sorted(v) for k, v in partitions_seen.items()} }"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
