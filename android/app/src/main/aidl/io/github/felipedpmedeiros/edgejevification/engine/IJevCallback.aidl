package io.github.felipedpmedeiros.edgejevification.engine;

import android.os.Bundle;

/** Callbacks from the Jeveration worker process (:lumenjev) back to the app process. */
oneway interface IJevCallback {
    void onPhase(String phase);
    void onCompleted(in Bundle result);
    void onFailed(String code, String message, String nativeLog);

    /**
     * What the run is doing, for the screen that draws it: "jevStage", "jevLayer", "jevCodes",
     * "jevFrame", "jevConvert" and "telemetry", each a flat bundle keyed by "type" (see RunEvents).
     */
    void onEvent(in Bundle event);
}
