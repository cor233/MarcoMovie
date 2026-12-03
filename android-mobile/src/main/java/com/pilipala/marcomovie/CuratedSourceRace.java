package com.pilipala.marcomovie;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.*;

/** Probes at most three sources concurrently. Only playable detail responses can win. */
final class CuratedSourceRace {
    static final class Match {
        final Cms.Site site;
        final Cms.Video video;
        final int score;

        Match(Cms.Site site, Cms.Video video, int score) {
            this.site = site;
            this.video = video;
            this.score = score;
        }
    }

    interface Probe {
        Match run(Cms.Site site) throws Exception;
    }

    static Match find(List<Cms.Site> sites, ExecutorService executor, Probe probe, long timeoutMs) {
        ExecutorCompletionService<Match> queue = new ExecutorCompletionService<>(executor);
        List<RequestScope> scopes = new ArrayList<>();
        List<Future<Match>> futures = new ArrayList<>();
        Match best = null;
        int next = 0, pending = 0;
        long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs);
        try {
            while (pending > 0 || next < sites.size()) {
                RequestScope.checkCurrent();
                while (pending < 3 && next < sites.size()) {
                    Cms.Site site = sites.get(next++);
                    RequestScope scope = new RequestScope();
                    scopes.add(scope);
                    futures.add(queue.submit(() -> scope.call(() -> probe.run(site))));
                    pending++;
                }
                Future<Match> done = queue.poll(deadline - System.nanoTime(), TimeUnit.NANOSECONDS);
                if (done == null) break;
                pending--;
                try {
                    Match result = done.get();
                    if (result != null
                            && (best == null
                                    || result.score > best.score
                                    || (result.score == best.score
                                            && sites.indexOf(result.site)
                                                    < sites.indexOf(best.site)))) best = result;
                    if (best != null && best.score == 100) break;
                } catch (ExecutionException ignored) {
                    /* Another source can still match. */
                }
            }
        } catch (InterruptedException | java.io.InterruptedIOException interrupted) {
            Thread.currentThread().interrupt();
            return null;
        } finally {
            for (RequestScope scope : scopes) scope.cancel();
            for (Future<?> f : futures) f.cancel(true);
        }
        return best;
    }
}
