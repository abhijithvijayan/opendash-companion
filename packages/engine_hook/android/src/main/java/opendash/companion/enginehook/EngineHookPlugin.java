package opendash.companion.enginehook;

import io.flutter.embedding.engine.plugins.FlutterPlugin;

/// Flutter registers only pubspec plugins on an engine it starts by itself,
/// as WorkManager's background one is, so the app's own channels would be
/// missing there. Being one, this hands each engine to the app, which sets
/// its channels up on it ([setListener], from the Application).
public final class EngineHookPlugin implements FlutterPlugin {
    public interface Listener {
        void attached(FlutterPluginBinding binding);

        void detached(FlutterPluginBinding binding);
    }

    private static volatile Listener listener;

    public static void setListener(Listener l) {
        listener = l;
    }

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        Listener l = listener;
        if (l != null) l.attached(binding);
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        Listener l = listener;
        if (l != null) l.detached(binding);
    }
}
