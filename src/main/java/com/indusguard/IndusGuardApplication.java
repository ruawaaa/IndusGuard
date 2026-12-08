package com.indusguard;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.scheduling.annotation.EnableScheduling;

@SpringBootApplication
@EnableScheduling
public class IndusGuardApplication {

    public static void main(String[] args) {
        SpringApplication.run(IndusGuardApplication.class, args);
    }
}
