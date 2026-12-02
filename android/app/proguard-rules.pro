# liblumenjev.so exports Java_io_github_felipedpmedeiros_edgejevification_engine_LumenJevNative_* and finds the JevListener callbacks by
# name with GetMethodID. R8 only sees an interface whose methods nobody calls from Java, so it would rename them and the
# native lookup would fail: the run screen would go blank in release builds only. Keep the class, the interface and the
# callbacks of whatever implements it (the worker's anonymous listener). Checked by tools/check_jni_callbacks.py.
-keep class io.github.felipedpmedeiros.edgejevification.engine.LumenJevNative { *; }
-keep interface io.github.felipedpmedeiros.edgejevification.engine.JevListener { *; }
-keepclassmembers class * implements io.github.felipedpmedeiros.edgejevification.engine.JevListener {
    void onStage(java.lang.String, java.lang.String, float);
    void onLayer(java.lang.String, int, int, float, int, int, float[], float[]);
    void onCodes(int, int, float[], float[]);
    void onFrame(int, int, float, int, int, byte[]);
    void onConvert(java.lang.String, long, long);
}
