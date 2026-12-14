package com.pilipala.marcomovie;

import java.io.*;
import java.util.*;

/** Local phonetic matching over real learned titles plus a licensed phrase dictionary. */
public final class PhoneticSearchIndex {
    static final class Entry {
        String text, full, initials;
        int weight;

        Entry(String t, String p, int w) {
            text = t;
            full = p.replace(" ", "");
            StringBuilder initials = new StringBuilder();
            for (String s : p.split(" ")) if (!s.isEmpty()) initials.append(s.charAt(0));
            this.initials = initials.toString();
            weight = w;
        }
    }

    static final class Path {
        String text;
        double score;

        Path(String t, double s) {
            text = t;
            score = s;
        }
    }

    static final class Token {
        final List<String> readings;
        final boolean clauseStart;

        Token(List<String> readings, boolean clauseStart) {
            this.readings = readings;
            this.clauseStart = clauseStart;
        }
    }

    private static final int BIT_FULL = 1;
    private static final int BIT_INIT = 2;
    private static final int BIT_MIXED = 4;

    private static final String[][] POLYPHONIC_OVERRIDES = {
        {"长", "chang", "zhang"},
        {"传", "zhuan", "chuan"},
        {"重", "chong", "zhong"},
        {"行", "xing", "hang"},
        {"乐", "le", "yue"},
        {"藏", "cang", "zang"},
        {"调", "tiao", "diao"},
        {"朝", "chao", "zhao"},
        {"奇", "qi", "ji"},
        {"宿", "su", "xiu"},
        {"弹", "dan", "tan"},
        {"强", "qiang", "jiang"},
        {"降", "jiang", "xiang"},
        {"觉", "jue", "jiao"},
        {"角", "jiao", "jue"},
        {"恶", "e", "wu"},
        {"还", "huan", "hai"},
        {"都", "dou", "du"},
        {"系", "xi", "ji"},
        {"单", "dan", "shan"},
        {"解", "jie", "xie"},
        {"曾", "ceng", "zeng"},
        {"叶", "ye", "xie"},
        {"率", "lv", "shuai"},
        {"省", "sheng", "xing"},
        {"盛", "sheng", "cheng"},
        {"秘", "mi", "bi"},
        {"阿", "a", "e"},
        {"卡", "ka", "qia"},
        {"壳", "ke", "qiao"},
        {"血", "xue", "xie"},
        {"薄", "bo", "bao"},
        {"露", "lu", "lou"},
        {"模", "mo", "mu"},
        {"折", "zhe", "she"},
        {"番", "fan", "pan"},
        {"巷", "xiang", "hang"},
        {"给", "gei", "ji"},
        {"劲", "jin", "jing"},
        {"蔓", "man", "wan"},
        {"弄", "nong", "long"},
        {"曝", "pu", "bao"},
        {"圈", "quan", "juan"},
        {"刹", "sha", "cha"},
        {"什", "shen", "shi"},
        {"似", "si", "shi"},
        {"吓", "xia", "he"},
        {"削", "xiao", "xue"},
        {"钥", "yao", "yue"},
        {"扎", "zha", "za"},
        {"粘", "zhan", "nian"},
        {"属", "shu", "zhu"},
    };

    final Map<Integer, List<String>> readings = new HashMap<>();
    final Map<Character, List<Entry>> words = new HashMap<>();
    final List<Entry> entries = new ArrayList<>();
    final LinkedHashMap<String, List<Entry>> titles = new LinkedHashMap<>();
    final LinkedHashMap<String, List<Entry>> hotTitles = new LinkedHashMap<>();
    private final Map<String, Token[]> titleTokens = new HashMap<>();
    private final LinkedHashMap<String, List<Entry>> dictionaryTitles = new LinkedHashMap<>();
    final List<String> preferred = new ArrayList<>();
    private boolean learningAllowed = true;

    /** Copy an assets-only dictionary; learned titles never cross Activity/space sessions. */
    public synchronized PhoneticSearchIndex newSession(boolean publicSpace) {
        PhoneticSearchIndex session = new PhoneticSearchIndex();
        session.readings.putAll(readings);
        session.words.putAll(words);
        session.entries.addAll(entries);
        session.dictionaryTitles.putAll(dictionaryTitles);
        session.titles.putAll(dictionaryTitles);
        for (String key : dictionaryTitles.keySet()) {
            Token[] toks = titleTokens.get(key);
            if (toks != null) session.titleTokens.put(key, toks);
        }
        session.learningAllowed = publicSpace;
        return session;
    }

    private PhoneticSearchIndex() {}

    static final class PreparedTitles {
        private final Map<String, List<Entry>> values = new LinkedHashMap<>();
        private final Map<String, Token[]> tokens = new HashMap<>();
    }

    /** Compute pronunciations on the worker without changing any visible/session state. */
    PreparedTitles prepareTitles(Collection<String> pending) {
        PreparedTitles result = new PreparedTitles();
        if (!learningAllowed) return result;
        for (String title : pending) {
            if (title == null || title.trim().isEmpty() || title.length() > 100) continue;
            result.values.put(title, titleEntries(title));
            result.tokens.put(title, tokenizeTitle(title));
            if (result.values.size() >= 400) break;
        }
        return result;
    }

    /** Caller validates its space on the UI thread; only bounded map updates happen here. */
    synchronized void learnPrepared(PreparedTitles prepared) {
        if (!learningAllowed) return;
        for (Map.Entry<String, List<Entry>> title : prepared.values.entrySet()) {
            String key = title.getKey();
            if (!titles.containsKey(key)) {
                titles.put(key, title.getValue());
                Token[] toks = prepared.tokens.get(key);
                titleTokens.put(key, toks != null ? toks : tokenizeTitle(key));
            }
        }
        while (titles.size() > 2000) {
            String oldest = titles.keySet().iterator().next();
            titles.remove(oldest);
            if (!hotTitles.containsKey(oldest)) titleTokens.remove(oldest);
        }
    }

    public PhoneticSearchIndex(InputStream characters, InputStream phrases) throws IOException {
        this(characters, phrases, null);
    }

    public PhoneticSearchIndex(
            InputStream characters, InputStream phrases, InputStream titlePhrases)
            throws IOException {
        try (BufferedReader reader =
                new BufferedReader(new InputStreamReader(characters, "UTF-8"))) {
            String line;
            while ((line = reader.readLine()) != null) {
                int split = line.indexOf('\t');
                if (split < 0 || line.startsWith("#")) continue;
                String py = line.substring(0, split), chars = line.substring(split + 1);
                for (int i = 0; i < chars.length(); ) {
                    int cp = chars.codePointAt(i);
                    List<String> p = readings.get(cp);
                    if (p == null) {
                        p = new ArrayList<>();
                        readings.put(cp, p);
                    }
                    if (!p.contains(py)) p.add(py);
                    i += Character.charCount(cp);
                }
            }
        }
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(phrases, "UTF-8"))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.startsWith("#")) continue;
                String[] parts = line.split("\t");
                if (parts.length < 3) continue;
                try {
                    Entry e = new Entry(parts[0], parts[1], Integer.parseInt(parts[2]));
                    if (e.full.isEmpty() || e.text.length() > 12) continue;
                    int cpCount = e.text.codePointCount(0, e.text.length());
                    if (cpCount == 1) {
                        addReading(e.text.codePointAt(0), e.full);
                    } else if (e.weight >= 50) {
                        String[] syllables = parts[1].trim().split("\\s+");
                        if (syllables.length == cpCount) {
                            int offset = 0;
                            for (int si = 0; si < cpCount; si++) {
                                int cp = e.text.codePointAt(offset);
                                offset += Character.charCount(cp);
                                String sy = normalize(syllables[si]);
                                if (sy.matches("[a-zv]+")) {
                                    addReading(cp, sy);
                                }
                            }
                        }
                    }
                    entries.add(e);
                    char firstChar = e.full.charAt(0);
                    List<Entry> wList = words.get(firstChar);
                    if (wList == null) {
                        wList = new ArrayList<>();
                        words.put(firstChar, wList);
                    }
                    wList.add(e);
                } catch (NumberFormatException ignored) {
                }
            }
        }
        applyPolyphonicOverrides();
        Collections.sort(entries, (a, b) -> Integer.compare(b.weight, a.weight));
        if (titlePhrases != null)
            try (BufferedReader reader =
                    new BufferedReader(new InputStreamReader(titlePhrases, "UTF-8"))) {
                String line;
                while ((line = reader.readLine()) != null) {
                    line = line.trim();
                    if (!line.isEmpty() && !line.startsWith("#")) learn(line);
                }
            }
        dictionaryTitles.putAll(titles);
    }

    private void addReading(int cp, String py) {
        if (py == null || py.isEmpty()) return;
        List<String> p = readings.get(cp);
        if (p == null) {
            p = new ArrayList<>();
            readings.put(cp, p);
        }
        if (!p.contains(py)) p.add(py);
    }

    private void applyPolyphonicOverrides() {
        for (String[] row : POLYPHONIC_OVERRIDES) {
            if (row.length < 2) continue;
            int cp = row[0].codePointAt(0);
            for (int i = 1; i < row.length; i++) {
                addReading(cp, row[i]);
            }
        }
    }

    public synchronized void learn(String title) {
        if (!learningAllowed
                || title == null
                || title.trim().isEmpty()
                || title.length() > 100
                || titles.containsKey(title)) return;
        titles.put(title, titleEntries(title));
        titleTokens.put(title, tokenizeTitle(title));
        while (titles.size() > 2000) {
            String oldest = titles.keySet().iterator().next();
            titles.remove(oldest);
            if (!hotTitles.containsKey(oldest)) titleTokens.remove(oldest);
        }
    }

    /** Registers live trending hot titles for initials/pinyin suggestions (public mode only). */
    public synchronized void learnHotTitles(Collection<String> incoming) {
        if (!learningAllowed || incoming == null || incoming.isEmpty()) return;
        for (String raw : incoming) {
            if (raw == null) continue;
            String title = raw.trim();
            if (title.isEmpty() || title.length() > 60 || hotTitles.containsKey(title)) continue;
            hotTitles.put(title, titleEntries(title));
            titleTokens.put(title, tokenizeTitle(title));
            if (hotTitles.size() >= 400) break;
        }
    }

    private List<Entry> titleEntries(String title) {
        List<String> variants = new ArrayList<>();
        variants.add("");
        String text = title.replaceAll("[\\s\\p{Punct}，。！？·《》【】（）]", "").toLowerCase(Locale.ROOT);
        for (int at = 0; at < text.length(); ) {
            int cp = text.codePointAt(at);
            at += Character.charCount(cp);
            List<String> syllables = readings.get(cp);
            if (syllables == null)
                syllables = Collections.singletonList(new String(Character.toChars(cp)));
            List<String> next = new ArrayList<>();
            for (String before : variants) {
                for (String py : syllables) {
                    next.add(before.isEmpty() ? py : before + " " + py);
                    if (next.size() >= 48) break;
                }
                if (next.size() >= 48) break;
            }
            variants = next;
        }
        List<Entry> values = new ArrayList<>();
        for (String variant : variants) values.add(new Entry(title, variant, 1000000));
        return values;
    }

    private static boolean isClauseDelimiter(int cp) {
        if (Character.isWhitespace(cp)) return true;
        return cp == '：' || cp == ':' || cp == '·' || cp == '-' || cp == '—' || cp == '–'
                || cp == '《' || cp == '》' || cp == '【' || cp == '】' || cp == '(' || cp == ')'
                || cp == '（' || cp == '）' || cp == '[' || cp == ']' || cp == '「' || cp == '」'
                || cp == '『' || cp == '』' || cp == '、' || cp == '，' || cp == ',' || cp == '。'
                || cp == '.' || cp == '！' || cp == '!' || cp == '？' || cp == '?' || cp == '/'
                || cp == '|' || cp == '_' || cp == '~';
    }

    private Token[] tokenizeTitle(String title) {
        if (title == null || title.isEmpty()) return new Token[0];
        List<Token> tokens = new ArrayList<>();
        boolean nextClauseStart = true;
        for (int at = 0; at < title.length(); ) {
            int cp = title.codePointAt(at);
            at += Character.charCount(cp);
            if (isClauseDelimiter(cp)) {
                nextClauseStart = true;
                continue;
            }
            List<String> sy = readings.get(cp);
            if (sy == null || sy.isEmpty()) {
                String ch =
                        new String(Character.toChars(cp))
                                .toLowerCase(Locale.ROOT)
                                .replace("ü", "v");
                if (ch.matches("[a-z0-9]")) {
                    sy = Collections.singletonList(ch);
                } else {
                    continue;
                }
            }
            tokens.add(new Token(sy, tokens.isEmpty() || nextClauseStart));
            nextClauseStart = false;
        }
        return tokens.toArray(new Token[0]);
    }

    private int scoreTitleMatch(String title, Token[] tokens, String q, boolean allowInterior) {
        if (title == null || q == null || q.isEmpty()) return 0;
        String literal = normalize(title);
        int best =
                literal.equals(q)
                        ? 13000
                        : literal.startsWith(q) ? 5000 : literal.contains(q) ? 900 : 0;
        if (tokens == null || tokens.length == 0) return best;
        int m = q.length();
        int n = tokens.length;
        int[] cur = new int[m + 1];
        int[] next = new int[m + 1];
        for (int s = 0; s < n; s++) {
            boolean atStart = (s == 0);
            boolean atClause = tokens[s].clauseStart;
            if (!atStart && !atClause && (!allowInterior || m < 3)) {
                continue;
            }
            if (n - s > m * 6 && !atStart && !atClause) {
                continue;
            }
            Arrays.fill(cur, 0);
            cur[0] = BIT_FULL | BIT_INIT;
            for (int t = s; t < n; t++) {
                Arrays.fill(next, 0);
                List<String> reads = tokens[t].readings;
                boolean anyNext = false;
                for (int j = 0; j < m; j++) {
                    int state = cur[j];
                    if (state == 0) continue;
                    char qch = q.charAt(j);
                    int remLen = m - j;
                    for (int ri = 0, rn = reads.size(); ri < rn; ri++) {
                        String py = reads.get(ri);
                        if (py.isEmpty()) continue;
                        int pyLen = py.length();
                        if (py.charAt(0) == qch) {
                            int stepMask =
                                    (state & BIT_INIT) != 0
                                            ? BIT_INIT
                                            : (j == 0 ? BIT_INIT : BIT_MIXED);
                            next[j + 1] |= stepMask;
                            anyNext = true;
                        }
                        if (pyLen > 1 && remLen >= pyLen && q.startsWith(py, j)) {
                            int stepMask =
                                    (state & BIT_FULL) != 0
                                            ? BIT_FULL
                                            : (j == 0 ? BIT_FULL : BIT_MIXED);
                            next[j + pyLen] |= stepMask;
                            anyNext = true;
                        } else if (remLen >= 2 && remLen < pyLen && py.startsWith(q.substring(j))) {
                            int stepMask = (state & BIT_FULL) != 0 ? BIT_FULL : BIT_MIXED;
                            next[m] |= stepMask;
                            anyNext = true;
                        }
                    }
                }
                if (next[m] != 0) {
                    int endMask = next[m];
                    int tierScore;
                    if (atStart) {
                        if (t == n - 1) {
                            tierScore = (endMask & (BIT_FULL | BIT_INIT)) != 0 ? 11500 : 11000;
                        } else if ((endMask & BIT_FULL) != 0) {
                            tierScore = 3600;
                        } else if ((endMask & BIT_MIXED) != 0) {
                            tierScore = 3100;
                        } else {
                            tierScore = 2400;
                        }
                    } else if (atClause) {
                        boolean wholeClause = (t == n - 1) || tokens[t + 1].clauseStart;
                        tierScore = wholeClause ? 9200 : 1800;
                    } else {
                        tierScore = 650;
                    }
                    if (tierScore > best) best = tierScore;
                }
                if (!anyNext) break;
                int[] tmp = cur;
                cur = next;
                next = tmp;
            }
        }
        return best;
    }

    public synchronized boolean matches(String title, String query) {
        if (title == null || query == null) return false;
        String q = normalize(query);
        if (q.isEmpty()) return false;
        if (title.toLowerCase(Locale.ROOT).contains(q) || normalize(title).contains(q)) return true;
        if (title.length() > 100) return false;
        // Matching private results must not populate suggestions or future request expansion.
        Token[] tokens = titleTokens.get(title);
        if (tokens == null) tokens = tokenizeTitle(title);
        return scoreTitleMatch(title, tokens, q, q.length() >= 3) > 0;
    }

    public synchronized void prefer(String title) {
        if (!learningAllowed || title == null || !title.matches(".*[\\u3400-\\u9fff].*")) return;
        learn(title);
        preferred.remove(title);
        preferred.add(0, title);
        while (preferred.size() > 20) preferred.remove(preferred.size() - 1);
    }

    /** Actual indexed & trending titles only: never present arbitrary pinyin decoding as a movie. */
    public synchronized List<String> suggestTitles(String query, int limit) {
        return suggestTitles(query, limit, false);
    }

    public synchronized List<String> suggestTitles(String query, int limit, boolean pinyinInput) {
        String q = normalize(query);
        if (q.isEmpty() || limit <= 0) return Collections.emptyList();
        Map<String, Integer> ranks = new HashMap<>();
        scoreTitleMap(titles, q, 0, ranks);
        if (learningAllowed && !hotTitles.isEmpty()) {
            scoreTitleMap(hotTitles, q, 650, ranks);
        }
        List<String> out = new ArrayList<>(ranks.keySet());
        Collections.sort(
                out,
                (x, y) -> {
                    if (pinyinInput) {
                        boolean chineseX =
                                !x.isEmpty()
                                        && Character.UnicodeBlock.of(x.charAt(0))
                                                == Character.UnicodeBlock.CJK_UNIFIED_IDEOGRAPHS;
                        boolean chineseY =
                                !y.isEmpty()
                                        && Character.UnicodeBlock.of(y.charAt(0))
                                                == Character.UnicodeBlock.CJK_UNIFIED_IDEOGRAPHS;
                        if (chineseX != chineseY) return chineseX ? -1 : 1;
                    }
                    int rank = Integer.compare(ranks.get(y), ranks.get(x));
                    return rank != 0 ? rank : x.compareTo(y);
                });
        return new ArrayList<>(out.subList(0, Math.min(out.size(), Math.min(8, limit))));
    }

    private void scoreTitleMap(
            Map<String, List<Entry>> source, String q, int bonus, Map<String, Integer> ranks) {
        boolean allowInterior = q.length() >= 3;
        for (String titleKey : source.keySet()) {
            Token[] tokens = titleTokens.get(titleKey);
            if (tokens == null) tokens = tokenizeTitle(titleKey);
            int rank = scoreTitleMatch(titleKey, tokens, q, allowInterior);
            if (rank > 0) {
                int recent = preferred.indexOf(titleKey);
                int recentBonus = recent >= 0 ? (1200 - recent) : 0;
                int finalScore = rank + bonus + recentBonus - Math.min(40, titleKey.length());
                Integer prev = ranks.get(titleKey);
                if (prev == null || finalScore > prev) {
                    ranks.put(titleKey, finalScore);
                }
            }
        }
    }

    public synchronized List<String> expand(String query) {
        String q = normalize(query);
        LinkedHashSet<String> out = new LinkedHashSet<>();
        if (!q.matches("[a-zv0-9]+") || q.length() < 2) {
            out.add(query.trim());
            return new ArrayList<>(out);
        }
        Map<String, Integer> ranks = new HashMap<>();
        collectExpandRanks(titles, q, 0, ranks);
        if (learningAllowed && !hotTitles.isEmpty()) {
            collectExpandRanks(hotTitles, q, 650, ranks);
        }
        List<String> ranked = new ArrayList<>(ranks.keySet());
        Collections.sort(
                ranked,
                (a, b) -> {
                    int rank = Integer.compare(ranks.get(b), ranks.get(a));
                    return rank != 0 ? rank : a.compareTo(b);
                });
        for (String title : ranked) {
            out.add(title);
            if (out.size() >= 4) break;
        }
        if (out.isEmpty()) {
            List<Path> decoded = decode(q);
            for (Path path : decoded) {
                out.add(path.text);
                if (out.size() >= 2) break;
            }
            if (out.isEmpty() && q.length() >= 2)
                for (Entry e : entries)
                    if (e.text.length() > 1 && e.initials.equals(q)) {
                        out.add(e.text);
                        if (out.size() >= 2) break;
                    }
        }
        out.add(query.trim());
        return new ArrayList<>(out);
    }

    private void collectExpandRanks(
            Map<String, List<Entry>> source, String q, int bonus, Map<String, Integer> ranks) {
        for (String titleKey : source.keySet()) {
            Token[] tokens = titleTokens.get(titleKey);
            if (tokens == null) tokens = tokenizeTitle(titleKey);
            int rank = scoreTitleMatch(titleKey, tokens, q, false);
            if (rank >= 1800) {
                int recent = preferred.indexOf(titleKey);
                int finalScore =
                        rank
                                + bonus
                                + (recent >= 0 ? (1000 - recent) : 0)
                                - Math.min(40, titleKey.length());
                Integer prevRank = ranks.get(titleKey);
                if (prevRank == null || finalScore > prevRank) {
                    ranks.put(titleKey, finalScore);
                }
            }
        }
    }

    /** Bound expanded requests while always preserving literal English/number/acronym searches. */
    public synchronized List<String> searchTerms(String query) {
        String literal = query.trim();
        List<String> variants = expand(literal);
        LinkedHashSet<String> terms = new LinkedHashSet<>();
        for (String candidate : variants)
            if (!candidate.equalsIgnoreCase(literal)) {
                terms.add(candidate);
                if (terms.size() == 2) break;
            }
        terms.add(literal);
        return new ArrayList<>(terms);
    }

    List<Path> decode(String query) {
        List<List<Path>> best = new ArrayList<>();
        for (int i = 0; i <= query.length(); i++) best.add(new ArrayList<>());
        best.get(0).add(new Path("", 0));
        for (int start = 0; start < query.length(); start++) {
            if (best.get(start).isEmpty()) continue;
            List<Entry> bucket = words.get(query.charAt(start));
            if (bucket == null) continue;
            for (Entry e : bucket) {
                if (!query.startsWith(e.full, start)) continue;
                int end = start + e.full.length();
                List<Path> target = best.get(end);
                for (Path previous : new ArrayList<>(best.get(start)))
                    target.add(
                            new Path(
                                    previous.text + e.text,
                                    previous.score
                                            + Math.log(Math.max(1, e.weight))
                                            - (e.text.length() == 1 ? 12 : 0)));
                Collections.sort(target, (a, b) -> Double.compare(b.score, a.score));
                while (target.size() > 3) target.remove(target.size() - 1);
            }
        }
        return best.get(query.length());
    }

    static String normalize(String query) {
        return query.toLowerCase(Locale.ROOT).replace("ü", "v").replaceAll("[\\s'’-]", "");
    }
}
