-- ============================================================================
-- IndusGuard PostgreSQL 16 + pgvector Unified Schema & Desensitized Seed Data
-- Aligned with: docs/01 v1.5, docs/03 v1.0, GLOSSARY.md, ADR 0001-0004
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS vector;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ----------------------------------------------------------------------------
-- 1. eam_device_asset: 设备主数据台账
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS eam_device_asset (
    id             BIGSERIAL PRIMARY KEY,
    device_code    VARCHAR(64)  NOT NULL UNIQUE,
    device_name    VARCHAR(128) NOT NULL,
    device_type    VARCHAR(64)  NOT NULL,
    workshop       VARCHAR(64)  NOT NULL,
    plc_protocol   VARCHAR(32)  NOT NULL,
    critical_level VARCHAR(16)  NOT NULL CHECK (critical_level IN ('A', 'B', 'C')),
    status         VARCHAR(32)  NOT NULL DEFAULT 'RUNNING' CHECK (status IN ('RUNNING', 'FAULT', 'MAINTENANCE')),
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 2. iot_alarm_event: 告警事件表（含类 Outbox 诊断状态机，ADR-0003）
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS iot_alarm_event (
    id              BIGSERIAL PRIMARY KEY,
    event_id        VARCHAR(128) NOT NULL UNIQUE,
    device_code     VARCHAR(64)  NOT NULL REFERENCES eam_device_asset(device_code),
    alarm_code      VARCHAR(64)  NOT NULL,
    alarm_level     VARCHAR(8)   NOT NULL CHECK (alarm_level IN ('P1', 'P2', 'P3')),
    metric_name     VARCHAR(64),
    metric_value    NUMERIC(18, 4),
    threshold_value NUMERIC(18, 4),
    metric_snapshot JSONB        NOT NULL DEFAULT '{}'::jsonb,
    trigger_count   INT          NOT NULL DEFAULT 1,
    process_status  VARCHAR(32)  NOT NULL DEFAULT 'TRIGGERED' CHECK (process_status IN ('TRIGGERED', 'MERGED', 'IGNORED')),
    diag_status     VARCHAR(32)  NOT NULL DEFAULT 'PENDING_DIAGNOSIS' CHECK (diag_status IN ('PENDING_DIAGNOSIS', 'DIAGNOSING', 'DONE', 'FAILED')),
    diag_started_at TIMESTAMPTZ,
    retry_count     INT          NOT NULL DEFAULT 0,
    occurred_at     TIMESTAMPTZ  NOT NULL,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_alarm_diag_sweep
    ON iot_alarm_event (diag_status, diag_started_at)
    WHERE diag_status IN ('PENDING_DIAGNOSIS', 'DIAGNOSING');

CREATE INDEX IF NOT EXISTS idx_alarm_device_code_time
    ON iot_alarm_event (device_code, alarm_code, occurred_at DESC);

-- ----------------------------------------------------------------------------
-- 3. eam_spare_part: 备件库存表（可用库存 = stock_qty - reserved_qty，ADR-0004）
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS eam_spare_part (
    id               BIGSERIAL PRIMARY KEY,
    part_code        VARCHAR(64)  NOT NULL UNIQUE,
    part_name        VARCHAR(128) NOT NULL,
    applicable_model VARCHAR(64)  NOT NULL,
    stock_qty        INT          NOT NULL CHECK (stock_qty >= 0),
    reserved_qty     INT          NOT NULL DEFAULT 0 CHECK (reserved_qty >= 0 AND reserved_qty <= stock_qty),
    safety_stock     INT          NOT NULL DEFAULT 2 CHECK (safety_stock >= 0),
    updated_at       TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

-- ----------------------------------------------------------------------------
-- 4. eam_work_order: 运维工单表（含条件部分唯一索引防并发双开，ADR-0003）
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS eam_work_order (
    id                  BIGSERIAL PRIMARY KEY,
    order_no            VARCHAR(64)  NOT NULL UNIQUE,
    device_code         VARCHAR(64)  NOT NULL REFERENCES eam_device_asset(device_code),
    alarm_code          VARCHAR(64)  NOT NULL,
    alarm_event_id      BIGINT       REFERENCES iot_alarm_event(id),
    alarm_count         INT          NOT NULL DEFAULT 1,
    fault_summary       VARCHAR(512) NOT NULL,
    ai_root_cause       TEXT,
    sop_reference       VARCHAR(256),
    confidence_level    VARCHAR(32)  NOT NULL CHECK (confidence_level IN ('HIGH', 'LOW_FALLBACK', 'RULE_DEGRADED')),
    suggested_part_code VARCHAR(64),
    part_stock_status   VARCHAR(32)  NOT NULL DEFAULT 'NONE' CHECK (part_stock_status IN ('SUFFICIENT', 'LOW_STOCK', 'OUT_OF_STOCK', 'NONE')),
    part_reserve_status VARCHAR(32)  NOT NULL DEFAULT 'NOT_RESERVED' CHECK (part_reserve_status IN ('NOT_RESERVED', 'RESERVED', 'PART_BACKORDER', 'CONSUMED', 'RELEASED')),
    priority            VARCHAR(8)   NOT NULL CHECK (priority IN ('P1', 'P2', 'P3')),
    order_status        VARCHAR(32)  NOT NULL DEFAULT 'PENDING_APPROVAL' CHECK (order_status IN ('PENDING_APPROVAL', 'DISPATCHED', 'REJECTED', 'CLOSED')),
    escalated_flag      BOOLEAN      NOT NULL DEFAULT FALSE,
    reviewer            VARCHAR(64),
    reject_reason       TEXT,
    final_root_cause    TEXT,
    part_consumed       BOOLEAN      NOT NULL DEFAULT FALSE,
    feedback_synced     BOOLEAN      NOT NULL DEFAULT FALSE,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    closed_at           TIMESTAMPTZ
);

-- 引擎层硬约束：同一设备同一故障码在任意时刻最多存在一张未闭环工单
CREATE UNIQUE INDEX IF NOT EXISTS uk_open_work_order
    ON eam_work_order (device_code, alarm_code)
    WHERE order_status IN ('PENDING_APPROVAL', 'DISPATCHED');

CREATE INDEX IF NOT EXISTS idx_work_order_device_closed
    ON eam_work_order (device_code, closed_at DESC)
    WHERE order_status = 'CLOSED';

CREATE INDEX IF NOT EXISTS idx_work_order_p1_overdue
    ON eam_work_order (priority, order_status, escalated_flag, created_at)
    WHERE priority = 'P1' AND order_status = 'PENDING_APPROVAL' AND escalated_flag = FALSE;

-- ----------------------------------------------------------------------------
-- 5. agent_audit_log: 全链路诊断与采纳审计表
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS agent_audit_log (
    id                   BIGSERIAL PRIMARY KEY,
    trace_id             VARCHAR(64) NOT NULL,
    order_no             VARCHAR(64) REFERENCES eam_work_order(order_no),
    retrieval_trace_json JSONB       NOT NULL DEFAULT '{}'::jsonb,
    tool_calls_json      JSONB       NOT NULL DEFAULT '[]'::jsonb,
    prompt_tokens        INT         NOT NULL DEFAULT 0,
    completion_tokens    INT         NOT NULL DEFAULT 0,
    latency_ms           BIGINT      NOT NULL DEFAULT 0,
    is_degraded          BOOLEAN     NOT NULL DEFAULT FALSE,
    degrade_reason       VARCHAR(64),
    is_adopted           BOOLEAN,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_audit_order_no ON agent_audit_log (order_no);
CREATE INDEX IF NOT EXISTS idx_audit_trace_id ON agent_audit_log (trace_id);
CREATE INDEX IF NOT EXISTS idx_audit_tool_calls_gin ON agent_audit_log USING GIN (tool_calls_json);

-- ----------------------------------------------------------------------------
-- 6. sop_knowledge_embedding: 白盒原生 PG Hybrid RAG 向量表（ADR-0001）
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sop_knowledge_embedding (
    embedding_id    UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    doc_id          VARCHAR(128) NOT NULL,
    parent_id       VARCHAR(128),
    content_hash    VARCHAR(64)  NOT NULL,
    version_id      INT          NOT NULL DEFAULT 1,
    is_active       BOOLEAN      NOT NULL DEFAULT TRUE,
    is_deleted      BOOLEAN      NOT NULL DEFAULT FALSE,
    embedding_model VARCHAR(64)  NOT NULL,
    embedding_dim   INT          NOT NULL,
    embedding       vector(1024),
    content         TEXT         NOT NULL,
    content_tsv     TSVECTOR     GENERATED ALWAYS AS (to_tsvector('simple', coalesce(content, ''))) STORED,
    metadata        JSONB        NOT NULL DEFAULT '{}'::jsonb,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sop_embedding_hnsw
    ON sop_knowledge_embedding USING hnsw (embedding vector_cosine_ops);

CREATE INDEX IF NOT EXISTS idx_sop_content_tsv_gin
    ON sop_knowledge_embedding USING GIN (content_tsv);

CREATE INDEX IF NOT EXISTS idx_sop_content_trgm_gin
    ON sop_knowledge_embedding USING GIN (content gin_trgm_ops);

CREATE INDEX IF NOT EXISTS idx_sop_metadata_gin
    ON sop_knowledge_embedding USING GIN (metadata);

CREATE INDEX IF NOT EXISTS idx_sop_doc_version_active
    ON sop_knowledge_embedding (doc_id, version_id, is_active, is_deleted);

-- ============================================================================
-- Desensitized Seed Data (4 Devices + 12 Spare Parts + 16 Historical Orders)
-- ============================================================================

INSERT INTO eam_device_asset (device_code, device_name, device_type, workshop, plc_protocol, critical_level, status) VALUES
    ('EQ-COAT-01',  '1号宽幅双面涂布机',   '宽幅涂布机',      '前段涂布车间', 'OPC-UA',     'A', 'RUNNING'),
    ('EQ-STACK-02', '2号高速切叠热压机',   '切叠热压机',      '中段叠片车间', 'OPC-UA',     'A', 'RUNNING'),
    ('EQ-FORM-03',  '3号拘束化成柜',       '拘束化成柜',      '后段化成车间', 'Modbus-TCP', 'A', 'RUNNING'),
    ('EQ-NMP-04',   '1号NMP回收风管系统',  'NMP回收风管系统', '前段涂布车间', 'Modbus-TCP', 'B', 'RUNNING')
ON CONFLICT (device_code) DO NOTHING;

INSERT INTO eam_spare_part (part_code, part_name, applicable_model, stock_qty, reserved_qty, safety_stock) VALUES
    ('PT-SSR-40A',   '40A固态继电器模块',         '宽幅涂布机',      4,  2, 5),  -- available=2 <= 5 (LOW_STOCK)
    ('PT-TC-K200',   'K型铠装热电偶探头',         '宽幅涂布机',     12,  0, 4),  -- available=12 > 4 (SUFFICIENT)
    ('PT-BLADE-650', '陶瓷涂布刮刀片(650mm)',     '宽幅涂布机',      8,  1, 3),  -- available=7 > 3  (SUFFICIENT)
    ('PT-PUMP-SEAL', '螺杆泵机械密封件',          '宽幅涂布机',      3,  1, 3),  -- available=2 <= 3 (LOW_STOCK)
    ('PT-SRV-DRV2K', '2kW伺服驱动器模块',         '切叠热压机',      1,  1, 2),  -- available=0      (OUT_OF_STOCK)
    ('PT-TENS-CELL', '极片张力称重传感器',        '切叠热压机',      6,  0, 2),  -- available=6 > 2  (SUFFICIENT)
    ('PT-HEAT-PAD',  '热压板硅胶加热膜',          '切叠热压机',      2,  0, 2),  -- available=2 <= 2 (LOW_STOCK)
    ('PT-CCD-LENS',  '纠偏工业相机定焦镜头',      '切叠热压机',      5,  0, 2),  -- available=5 > 2  (SUFFICIENT)
    ('PT-NTC-CH16',  '化成通道NTC测温线束',       '拘束化成柜',     20,  2, 6),  -- available=18 > 6 (SUFFICIENT)
    ('PT-CYL-P80',   '拘束压床气动比例阀',        '拘束化成柜',      2,  1, 2),  -- available=1 <= 2 (LOW_STOCK)
    ('PT-VFD-15KW',  '15kW风机变频器功率板',      'NMP回收风管系统', 1,  0, 2),  -- available=1 <= 2 (LOW_STOCK)
    ('PT-DIFFP-500', '风管微差压变送器(0-500Pa)', 'NMP回收风管系统', 9,  0, 3)   -- available=9 > 3  (SUFFICIENT)
ON CONFLICT (part_code) DO NOTHING;

-- 16 historical CLOSED work orders (spanning 1 to 28 days ago for 7-day recent repair queries)
INSERT INTO eam_work_order (
    order_no, device_code, alarm_code, alarm_count, fault_summary, ai_root_cause, sop_reference,
    confidence_level, suggested_part_code, part_stock_status, part_reserve_status, priority,
    order_status, reviewer, final_root_cause, part_consumed, feedback_synced, created_at, closed_at
) VALUES
    ('WO-HIST-001', 'EQ-COAT-01', 'ALM_TEMP_204', 18, '3区烘箱温度超上限148℃', '固态继电器触点粘连导致加热管常通', 'SOP-COAT-01 v2.1 > 4.2节', 'HIGH', 'PT-SSR-40A', 'LOW_STOCK', 'CONSUMED', 'P1', 'CLOSED', 'eng_zhang', '断电LOTO后测得3区SSR输出端击穿常通，更换PT-SSR-40A并空载升温验收135℃稳定', TRUE, TRUE, NOW() - INTERVAL '2 days', NOW() - INTERVAL '2 days' + INTERVAL '45 minutes'),
    ('WO-HIST-002', 'EQ-COAT-01', 'ALM_PUMP_108', 6,  '螺杆泵出口浆料压力波动超±0.08MPa', '螺杆泵入口过滤网堵塞或机械密封微漏', 'SOP-COAT-01 v2.1 > 3.1节', 'HIGH', 'PT-PUMP-SEAL', 'LOW_STOCK', 'RELEASED', 'P2', 'CLOSED', 'eng_zhang', '拆检发现入口滤篮沉积浆料结块，清洗滤网后压力恢复0.35MPa平稳，未更换密封件', FALSE, TRUE, NOW() - INTERVAL '4 days', NOW() - INTERVAL '4 days' + INTERVAL '35 minutes'),
    ('WO-HIST-003', 'EQ-COAT-01', 'ALM_WEAR_501', 3,  '涂布刮刀累计走带寿命达48000m预警', '陶瓷刮刀接近额定寿命50000m需计划更换', 'SOP-COAT-01 v2.1 > 5.1节', 'HIGH', 'PT-BLADE-650', 'SUFFICIENT', 'CONSUMED', 'P3', 'CLOSED', 'eng_li', '利用换卷窗口更换PT-BLADE-650并复位PLC易损件已用米数计数器，面密度复检合格', TRUE, TRUE, NOW() - INTERVAL '6 days', NOW() - INTERVAL '6 days' + INTERVAL '50 minutes'),
    ('WO-HIST-004', 'EQ-COAT-01', 'ALM_TEMP_204', 25, '1区烘箱测温跳变触发高温报警', 'K型热电偶接线端子松动造成温控读数漂移', 'SOP-COAT-01 v2.1 > 4.2节', 'HIGH', 'PT-TC-K200', 'SUFFICIENT', 'CONSUMED', 'P1', 'CLOSED', 'eng_zhang', '检查1区热电偶探头阻抗异常且引线老化，更换PT-TC-K200并校验温差在±1℃内', TRUE, TRUE, NOW() - INTERVAL '14 days', NOW() - INTERVAL '14 days' + INTERVAL '40 minutes'),
    ('WO-HIST-005', 'EQ-COAT-01', 'ALM_PUMP_108', 9,  '涂布腔体供料压力偏低', '螺杆泵机械密封磨损导致轻微泄压', 'SOP-COAT-01 v2.1 > 3.1节', 'HIGH', 'PT-PUMP-SEAL', 'LOW_STOCK', 'CONSUMED', 'P2', 'CLOSED', 'eng_li', '拆解螺杆泵确认机械密封端面划伤渗液，更换PT-PUMP-SEAL后保压测试30分钟无降压', TRUE, FALSE, NOW() - INTERVAL '22 days', NOW() - INTERVAL '22 days' + INTERVAL '80 minutes'),

    ('WO-HIST-006', 'EQ-STACK-02', 'ALM_SERVO_042', 12, 'Z轴叠片台伺服驱动过载报警停机', '伺服导轨积粉阻力增大触发过流保护', 'SOP-STACK-02 v1.4 > 2.1节', 'HIGH', 'PT-SRV-DRV2K', 'LOW_STOCK', 'RELEASED', 'P1', 'CLOSED', 'eng_wang', '停机清洁Z轴直线导轨极片粉尘并重新加注锂基润滑脂，伺服电流回落至额定62%', FALSE, TRUE, NOW() - INTERVAL '1 day', NOW() - INTERVAL '1 day' + INTERVAL '30 minutes'),
    ('WO-HIST-007', 'EQ-STACK-02', 'ALM_TENS_115', 5,  '放卷极片张力超上限32N', '磁粉制动器输出偏高或张力传感器零点漂移', 'SOP-STACK-02 v1.4 > 3.2节', 'HIGH', 'PT-TENS-CELL', 'SUFFICIENT', 'CONSUMED', 'P2', 'CLOSED', 'eng_wang', '标准砝码标定发现左侧张力传感器线性失真，更换PT-TENS-CELL后张力稳定在22±0.5N', TRUE, TRUE, NOW() - INTERVAL '5 days', NOW() - INTERVAL '5 days' + INTERVAL '55 minutes'),
    ('WO-HIST-008', 'EQ-STACK-02', 'ALM_ALIGN_209', 4,  '极片视觉纠偏连续超±0.35mm', '纠偏镜头表面附着粉尘导致边缘识别抖动', 'SOP-STACK-02 v1.4 > 4.1节', 'HIGH', 'PT-CCD-LENS', 'SUFFICIENT', 'RELEASED', 'P2', 'CLOSED', 'eng_zhao', '无尘布蘸无水乙醇清洁视觉镜头并重做九点标定，对齐偏差恢复至±0.08mm内', FALSE, TRUE, NOW() - INTERVAL '11 days', NOW() - INTERVAL '11 days' + INTERVAL '25 minutes'),
    ('WO-HIST-009', 'EQ-STACK-02', 'ALM_SERVO_042', 19, '热压工位伺服驱动器报错过载', '伺服驱动模块IGBT老化引发过流跳闸', 'SOP-STACK-02 v1.4 > 2.1节', 'HIGH', 'PT-SRV-DRV2K', 'LOW_STOCK', 'CONSUMED', 'P1', 'CLOSED', 'eng_wang', '空载脱开联轴器仍报过载代码，确认驱动器内部模块故障，更换PT-SRV-DRV2K复机正常', TRUE, TRUE, NOW() - INTERVAL '19 days', NOW() - INTERVAL '19 days' + INTERVAL '90 minutes'),

    ('WO-HIST-010', 'EQ-FORM-03', 'ALM_THERM_301', 15, '第12通道充放电温度超55℃联锁停机', '通道NTC测温线束虚接或电芯局部接触阻抗高', 'SOP-FORM-03 v1.2 > 2.1节', 'HIGH', 'PT-NTC-CH16', 'SUFFICIENT', 'CONSUMED', 'P1', 'CLOSED', 'eng_chen', '红外热像仪复核电芯表面仅34℃，确认第12通道NTC线束断裂跳变，更换PT-NTC-CH16', TRUE, TRUE, NOW() - INTERVAL '3 days', NOW() - INTERVAL '3 days' + INTERVAL '40 minutes'),
    ('WO-HIST-011', 'EQ-FORM-03', 'ALM_PRESS_214', 7,  '拘束压床保压压力跌落至180kPa以下', '气动比例阀阀芯卡滞或气管接头漏气', 'SOP-FORM-03 v1.2 > 3.1节', 'HIGH', 'PT-CYL-P80', 'LOW_STOCK', 'CONSUMED', 'P2', 'CLOSED', 'eng_chen', '检漏排除气管漏气后测得比例阀响应滞后，更换PT-CYL-P80并重新标定250kPa保压曲线', TRUE, TRUE, NOW() - INTERVAL '6 days', NOW() - INTERVAL '6 days' + INTERVAL '65 minutes'),
    ('WO-HIST-012', 'EQ-FORM-03', 'ALM_THERM_301', 10, '第4通道温升速率超限报警', '探针压块松动导致极耳接触电阻升高发热', 'SOP-FORM-03 v1.2 > 2.1节', 'HIGH', 'PT-NTC-CH16', 'SUFFICIENT', 'RELEASED', 'P1', 'CLOSED', 'eng_chen', '停机紧固第4通道充放电铜排探针并打磨氧化层，满流测试温升恢复正常，未耗备件', FALSE, TRUE, NOW() - INTERVAL '16 days', NOW() - INTERVAL '16 days' + INTERVAL '50 minutes'),

    ('WO-HIST-013', 'EQ-NMP-04', 'ALM_VFD_102', 11, '排风主风机变频器过流跳闸', '风机叶轮NMP冷凝结晶附着导致负载转矩过大', 'SOP-NMP-04 v1.0 > 2.1节', 'HIGH', 'PT-VFD-15KW', 'LOW_STOCK', 'RELEASED', 'P1', 'CLOSED', 'eng_liu', '挂牌断电后清理排风机叶轮表面凝结物并检查皮带张紧度，重启后运行电流恢复19.5A', FALSE, TRUE, NOW() - INTERVAL '2 days', NOW() - INTERVAL '2 days' + INTERVAL '70 minutes'),
    ('WO-HIST-014', 'EQ-NMP-04', 'ALM_DIFFP_118', 6,  '主风管静压差跌破120Pa下限', '初效滤网堵塞或微差压变送器导压管积液', 'SOP-NMP-04 v1.0 > 3.1节', 'HIGH', 'PT-DIFFP-500', 'SUFFICIENT', 'RELEASED', 'P2', 'CLOSED', 'eng_liu', '排放导压管底部冷凝积液并更换堵塞滤棉后，主风管压差恢复至260Pa正常区间', FALSE, TRUE, NOW() - INTERVAL '5 days', NOW() - INTERVAL '5 days' + INTERVAL '35 minutes'),
    ('WO-HIST-015', 'EQ-NMP-04', 'ALM_NMP_405', 8,  '排风末端NMP浓度超850ppm预警', '冷凝换热器冷冻水进水温度偏高导致回收效率下降', 'SOP-NMP-04 v1.0 > 4.1节', 'HIGH', 'NONE', 'NONE', 'NOT_RESERVED', 'P2', 'CLOSED', 'eng_liu', '排查发现冷冻水电动调节阀开度卡在45%，手动复位并清理Y型过滤器后排风浓度降至210ppm', FALSE, TRUE, NOW() - INTERVAL '12 days', NOW() - INTERVAL '12 days' + INTERVAL '60 minutes'),
    ('WO-HIST-016', 'EQ-NMP-04', 'ALM_DIFFP_118', 5,  '风压差信号持续报-50Pa异常值', '微差压变送器膜片损坏输出漂移', 'SOP-NMP-04 v1.0 > 3.1节', 'HIGH', 'PT-DIFFP-500', 'SUFFICIENT', 'CONSUMED', 'P2', 'CLOSED', 'eng_liu', '手持微压计实测风管压差正常240Pa，确认变送器零点漂移失效，更换PT-DIFFP-500', TRUE, TRUE, NOW() - INTERVAL '25 days', NOW() - INTERVAL '25 days' + INTERVAL '45 minutes')
ON CONFLICT (order_no) DO NOTHING;
