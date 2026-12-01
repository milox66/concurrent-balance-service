package com.challenge.balance.support;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Race-maximizing test harness: every task is parked behind a single start gate and released at once. */
public final class Concurrently {

    private Concurrently() { }

    /** Runs all tasks on virtual threads released simultaneously; returns every exception that was thrown. */
    public static List<Throwable> runAll(List<Runnable> tasks) throws InterruptedException {
        CountDownLatch ready = new CountDownLatch(tasks.size());
        CountDownLatch go = new CountDownLatch(1);
        List<Throwable> failures = Collections.synchronizedList(new ArrayList<>());
        try (ExecutorService pool = Executors.newVirtualThreadPerTaskExecutor()) {
            for (Runnable task : tasks) {
                pool.submit(() -> {
                    ready.countDown();
                    try {
                        go.await();
                        task.run();
                    } catch (Throwable t) {
                        failures.add(t);
                    }
                });
            }
            ready.await();
            go.countDown();
        }   // close() waits for every task to finish
        return failures;
    }
}