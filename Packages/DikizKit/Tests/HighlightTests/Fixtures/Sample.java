package com.example;

import java.util.List;

/** Synthetic Java class. */
public class Sample {
    private final List<String> names;

    public Sample(List<String> names) { this.names = names; }

    public long count(String prefix) {
        return names.stream().filter(n -> n.startsWith(prefix)).count();
    }
}
