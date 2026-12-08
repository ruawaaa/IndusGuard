package com.indusguard;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.simple.JdbcClient;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * Task 1 底座验收冒烟测试：验证 Spring Boot 能正常启动并连库查询 PG 16 + pgvector 种子数据。
 */
@SpringBootTest
class IndusGuardBootstrapTest {

    @Autowired
    private JdbcClient jdbcClient;

    @Test
    void shouldConnectToPostgresWithPgvectorAndSeedData() {
        Integer vectorExtCount = jdbcClient.sql(
                        "SELECT COUNT(*) FROM pg_extension WHERE extname IN ('vector', 'pg_trgm')")
                .query(Integer.class)
                .single();
        assertThat(vectorExtCount).isEqualTo(2);

        Integer deviceCount = jdbcClient.sql("SELECT COUNT(*) FROM eam_device_asset")
                .query(Integer.class)
                .single();
        assertThat(deviceCount).isGreaterThanOrEqualTo(4);

        Integer sparePartCount = jdbcClient.sql("SELECT COUNT(*) FROM eam_spare_part")
                .query(Integer.class)
                .single();
        assertThat(sparePartCount).isGreaterThanOrEqualTo(12);

        Integer historyOrderCount = jdbcClient.sql(
                        "SELECT COUNT(*) FROM eam_work_order WHERE order_status = 'CLOSED'")
                .query(Integer.class)
                .single();
        assertThat(historyOrderCount).isGreaterThanOrEqualTo(16);

        Integer partialUniqueIdxCount = jdbcClient.sql(
                        "SELECT COUNT(*) FROM pg_indexes WHERE indexname = 'uk_open_work_order'")
                .query(Integer.class)
                .single();
        assertThat(partialUniqueIdxCount).isEqualTo(1);
    }
}
