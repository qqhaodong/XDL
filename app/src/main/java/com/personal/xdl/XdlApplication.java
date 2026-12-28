package com.personal.xdl;

import android.app.Application;

/** Owns the process-wide queue, independent of any activity or foreground service. */
public final class XdlApplication extends Application {
    private Downloads downloads;

    Downloads downloads() {
        // All queue access starts on the main thread.
        if (downloads == null) downloads = new Downloads(this);
        return downloads;
    }
}
