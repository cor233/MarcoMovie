package com.pilipala.marcomovie;

import java.util.Collections;
import java.util.List;

final class LiveOrderPolicy {
    static final long SAVE_DELAY_MS = 500L;
    static final long MANAGE_ID = Long.MIN_VALUE;

    static int moveAdjacent(List<?> rows, int current, int direction) {
        int next = current + direction;
        if ((direction != -1 && direction != 1) || current < 0 || current >= rows.size()
                || next < 0 || next >= rows.size()) return -1;
        Collections.swap(rows, current, next);
        return next;
    }

    static long groupId(String name) {
        long id = 0xcbf29ce484222325L;
        for (int i = 0; i < name.length(); i++) id = (id ^ name.charAt(i)) * 0x100000001b3L;
        return id == MANAGE_ID ? MANAGE_ID + 1 : id;
    }
}
