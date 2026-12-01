package com.challenge.balance.domain;

import java.math.BigInteger;
import java.util.List;

public record AuditReport(
        boolean consistent,
        int accounts,
        BigInteger totalBalance,
        List<String> violations) {
}