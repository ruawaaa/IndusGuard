# IndusGuard（智造盾）

面向新能源锂电 / 储能连续生产场景的 **工业 IoT & EAM 智能运维工单 Agent**。

## 核心技术栈

- **Backend**: Java 21 + Spring Boot `3.5.16`
- **AI Orchestration**: LangChain4j `1.24.1`（纯 GA 模块：`langchain4j` / `langchain4j-open-ai` / `langchain4j-ollama`；云端百炼 Qwen3 与本地 Ollama 双模切换）
- **Unified Database & Vector**: PostgreSQL 16 + `pgvector` (`com.pgvector:pgvector:0.1.6`) + Spring `JdbcClient` 原生 Hybrid RAG（无黑盒 `EmbeddingStore`）
- **Streaming & Debounce**: Apache Kafka (KRaft) + Redis 7 (Lua 分级防抖)
- **Delivery**: Docker Compose 3 容器轻量化内网私有化底座

## 5 大深模块架构

1. **`AlarmIngestion`** (`com.indusguard.ingestion`): 分区保序消费、Redis Lua 分级防抖、PG 未闭环工单初筛、类 Outbox 持久化状态机与 30s 补偿扫尾
2. **`MaintenanceKnowledge`** (`com.indusguard.knowledge`): SOP 面包屑切片、SHA-256 增量去重、PG 单库事务原子切版、Embedding 空间强一致校验与原生 Hybrid RAG
3. **`FaultDiagnosis`** (`com.indusguard.diagnosis`): 乐观锁抢占、3 个纯只读 `@Tool`（LLM 零写权限）、Structured Output (`DiagnosisReport`)、确定性硬校验、超时降级 `RULE_DEGRADED` 与全链路审计
4. **`EamAsset`** (`com.indusguard.eam`): `EamGateway` 防腐层、设备台账与近 7 天维保史、3 档库存水位、并发防超卖原子预占与关单核销/释放
5. **`WorkOrderWorkflow`** (`com.indusguard.workflow`): `ON CONFLICT` 草稿归并、人工闭环审批（零库存标 `PART_BACKORDER` 不阻断抢修）、P1 超 10 分钟升级提醒班长、≥20 字防污染同库 ACID 知识回流

## 快速启动本地底座

```bash
docker compose up -d
docker compose ps
mvn test
```
