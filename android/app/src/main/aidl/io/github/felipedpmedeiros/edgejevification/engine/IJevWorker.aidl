package io.github.felipedpmedeiros.edgejevification.engine;

import android.os.Bundle;
import io.github.felipedpmedeiros.edgejevification.engine.IJevCallback;

/** Control surface of the isolated Jeveration worker (process :lumenjev). */
interface IJevWorker {
    /** Starts a generation on the worker thread and returns immediately. */
    void generate(in Bundle request, IJevCallback callback);

    void cancel();

    Bundle status();

    /** Frees the loaded model; the next generation loads it again. */
    void releaseContext();
}
