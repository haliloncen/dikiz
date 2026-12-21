package works.halil.dikiz;

import java.io.Serializable;

/** Synthetic class for Dikiz tests. */
public final class Main implements Serializable, Runnable {
    private static final long serialVersionUID = 1L;
    private final int answer = 42;

    public static void main(String[] args) { new Main().run(); }

    @Override public void run() { System.out.println("dikiz " + answer); }

    int twice(int x) { return x * 2; }
}
