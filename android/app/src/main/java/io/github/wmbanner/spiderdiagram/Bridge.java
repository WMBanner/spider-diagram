package io.github.wmbanner.spiderdiagram;

import android.app.ActivityManager;
import android.content.ActivityNotFoundException;
import android.content.ContentResolver;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.util.Base64;
import android.util.Log;
import android.webkit.JavascriptInterface;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * The launcher's side of the page's /api/... requests (see route() in spider-diagram.py), on Android.
 * A WebView can't read the body of a page's POST request, so the page's script (PAGE_SCRIPT) passes
 * them here instead: {@link #call} does the work off the main thread and answers with window.__spiderReply.
 * "Paths" are Android content addresses (content://...), which the page treats as opaque names.
 */
public class Bridge {
    private static final String TAG = "SpiderDiagram";

    /** Goes where the launcher puts its own script (&lt;!--spider-host--&gt;), before the page's code runs. */
    static final String PAGE_SCRIPT = "<script>\n"
        + "window.SPIDER_HOST = { token: 'android' };\n"
        + "(() => {\n"
        + "  const waiting = new Map(); let next = 0;\n"
        + "  window.__spiderReply = (id, status, body) => {\n"
        + "    const done = waiting.get(id);\n"
        + "    if (done) { waiting.delete(id); done(new Response(body, { status, headers: { 'Content-Type': 'application/json' } })); }\n"
        + "  };\n"
        + "  const pageFetch = window.fetch.bind(window);\n"
        + "  window.fetch = (url, opts) => {\n"
        + "    const u = typeof url === 'string' ? url : (url && url.url) || '';\n"
        + "    if (!u.startsWith('/api/')) return pageFetch(url, opts);\n"
        + "    return new Promise(done => { const id = ++next; waiting.set(id, done);\n"
        + "      SpiderAndroid.call(id, u, opts && typeof opts.body === 'string' ? opts.body : '{}'); });\n"
        + "  };\n"
        // The launcher watches a connection per tab to know when to stop; an app just stops when it's closed.
        + "  const PageEventSource = window.EventSource;\n"
        + "  window.EventSource = function (u) { return String(u).startsWith('/api/alive') ? { close() {}, onerror: null } : new PageEventSource(u); };\n"
        + "  addEventListener('DOMContentLoaded', () => {\n"
        + "    const meta = document.querySelector('meta[name=\"theme-color\"]');\n"
        + "    if (!meta) return;\n"
        + "    const tell = () => SpiderAndroid.themeColor(meta.content || '');\n"
        + "    tell(); new MutationObserver(tell).observe(meta, { attributes: true });\n"
        + "  });\n"
        + "})();\n"
        + "</script>";

    private final MainActivity app;
    private final Library library;
    private final ExecutorService work = Executors.newSingleThreadExecutor();
    // The library scan gets its own thread: through a cloud folder (RCX, say) it can take a long time,
    // and opening or saving a diagram mustn't queue up behind it.
    private final ExecutorService scanner = Executors.newSingleThreadExecutor();
    private Pending pending;   // the request waiting for a picker

    private static final class Pending {
        final int id; final String path; final JSONObject req;
        Pending(int id, String path, JSONObject req) { this.id = id; this.path = path; this.req = req; }
    }

    Bridge(MainActivity app) {
        this.app = app;
        this.library = new Library(app);
    }

    void shutdown() { work.shutdownNow(); scanner.shutdownNow(); }

    @JavascriptInterface
    public void call(int id, String path, String body) {
        boolean scan = "/api/library".equals(path) && (body == null || !body.contains("\"cached\":true"));
        (scan ? scanner : work).execute(() -> {
            try {
                JSONObject req = new JSONObject(body == null || body.isEmpty() ? "{}" : body);
                JSONObject res = route(id, path, req);
                if (res != null) reply(id, 200, res);   // (null: a picker is open, and answers when it closes)
            } catch (UnknownEndpoint e) {
                reply(id, 404, error("unknown endpoint"));
            } catch (Updater.Offline e) {   // (no internet isn't a fault: the page doesn't log it)
                try { reply(id, 503, error(e.getMessage()).put("offline", true)); } catch (JSONException ignored) { }
            } catch (Exception e) {
                Log.e(TAG, path + " failed", e);
                reply(id, 500, error(message(e)));
            }
        });
    }

    @JavascriptInterface
    public void themeColor(String css) {
        app.runOnUiThread(() -> app.themeColor(css));
    }

    private JSONObject route(int id, String path, JSONObject req) throws Exception {
        switch (path) {
            case "/api/ping": return new JSONObject().put("ok", true);
            case "/api/about": return about();
            case "/api/library": {
                String last = req.optBoolean("cached") ? library.cached() : null;   // the last list now, a fresh one next
                return last != null ? new JSONObject(last).put("stale", true) : library.list();
            }
            case "/api/library/remove-folder":
                library.removeFolder(req.optString("path"));
                return library.list();
            case "/api/open-path": {
                Uri u = Uri.parse(req.getString("path"));
                String text = new String(read(u), StandardCharsets.UTF_8);
                library.remember(u);
                return info(u).put("text", text);
            }
            case "/api/save": {
                Uri u = Uri.parse(req.getString("path"));
                write(u, req.getString("data").getBytes(StandardCharsets.UTF_8));
                library.remember(u);
                return info(u);
            }
            case "/api/open":
                return pick(id, path, req, new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"));
            case "/api/save-as":
                return pick(id, path, req, create(req.optString("suggested", "diagram.spider"), "application/octet-stream"));
            case "/api/export":
            case "/api/export-png": {
                String kind = req.optString("kind", "png");
                return pick(id, path, req, create(req.optString("suggested", "diagram." + kind), Library.mimeFor(kind)));
            }
            case "/api/library/add-folder":
                return pick(id, path, req, new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE));
            case "/api/log": {
                JSONArray entries = req.optJSONArray("entries");
                for (int i = 0; entries != null && i < Math.min(entries.length(), 20); i++) {
                    JSONObject e = entries.optJSONObject(i);
                    if (e != null) Log.e(TAG, "page " + e.optString("where") + ": " + e.optString("message") + "\n" + e.optString("stack"));
                }
                return new JSONObject();
            }
            case "/api/install": return new JSONObject().put("message", "Spider Diagram is already installed on this phone.");
            case "/api/update/check": return updater().check();
            case "/api/update/apply": return updater().apply();
            case "/api/reveal":
            case "/api/log/show":
                throw new IOException("That isn't available on Android.");
            default: throw new UnknownEndpoint();
        }
    }

    // ---------- pickers ----------

    private static Intent create(String name, String mime) {
        return new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType(mime).putExtra(Intent.EXTRA_TITLE, name);
    }

    private JSONObject pick(int id, String path, JSONObject req, Intent intent) throws IOException {
        synchronized (this) {
            if (pending != null) throw new IOException("Another file window is already open.");
            pending = new Pending(id, path, req);
        }
        app.runOnUiThread(() -> {
            try {
                app.startActivityForResult(intent, MainActivity.PICK_BRIDGE);
            } catch (ActivityNotFoundException e) {
                picked(null);
            }
        });
        return null;
    }

    /** The picker closed: uri is what was chosen, or null if it was cancelled. */
    void picked(Uri uri) {
        final Pending p;
        synchronized (this) { p = pending; pending = null; }
        if (p == null) return;
        work.execute(() -> {
            try {
                reply(p.id, 200, uri == null ? new JSONObject().put("cancelled", true) : finishPick(p, uri));
            } catch (Exception e) {
                Log.e(TAG, p.path + " failed", e);
                reply(p.id, 500, error(message(e)));
            }
        });
    }

    private JSONObject finishPick(Pending p, Uri uri) throws Exception {
        switch (p.path) {
            case "/api/open": {
                library.keep(uri, true);
                String text = new String(read(uri), StandardCharsets.UTF_8);
                library.remember(uri);
                return info(uri).put("text", text);
            }
            case "/api/save-as":
                library.keep(uri, true);
                write(uri, p.req.getString("data").getBytes(StandardCharsets.UTF_8));
                library.remember(uri);
                return info(uri);
            case "/api/library/add-folder":
                library.addFolder(uri);
                return library.list();
            default:   // exports
                write(uri, Base64.decode(p.req.getString("data"), Base64.DEFAULT));
                return info(uri);
        }
    }

    /** A file opened from another app: keep access to it if Android allows (it often only lends it while the app is open). */
    void opened(Uri uri) {
        work.execute(() -> library.keep(uri, false));
    }

    // ---------- files ----------

    private byte[] read(Uri u) throws IOException {
        ContentResolver cr = app.getContentResolver();
        try (InputStream in = cr.openInputStream(u)) {
            if (in == null) throw new FileNotFoundException("Couldn't open that file");
            return readAll(in);
        } catch (SecurityException e) {
            throw new IOException("Spider Diagram no longer has permission to open that file. Open it again from Open.");
        }
    }

    private void write(Uri u, byte[] data) throws IOException {
        ContentResolver cr = app.getContentResolver();
        OutputStream out;
        try {
            try {
                out = cr.openOutputStream(u, "wt");   // (replace, not overwrite in place: a shorter file mustn't keep the old ending)
            } catch (IllegalArgumentException | UnsupportedOperationException | FileNotFoundException e) {
                out = cr.openOutputStream(u, "w");
            }
        } catch (SecurityException e) {
            throw new IOException("Android only let Spider Diagram read this file, not change it. Use Save as to keep your changes.");
        }
        if (out == null) throw new FileNotFoundException("Couldn't save to that file");
        try (OutputStream o = out) { o.write(data); }
    }

    private JSONObject info(Uri u) throws JSONException {
        return new JSONObject().put("path", u.toString()).put("name", library.name(u)).put("label", library.label(u));
    }

    static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        byte[] chunk = new byte[65536];
        for (int n; (n = in.read(chunk)) > 0; ) buf.write(chunk, 0, n);
        return buf.toByteArray();
    }

    // ---------- about ----------

    private String version;
    private Updater updater;

    /** The page's own version and update address (stamped in when it's published; "dev" and none for the working copy). */
    private synchronized Updater updater() throws IOException {
        if (updater == null) {
            String page = app.readAsset("index.html");
            Matcher v = Pattern.compile("const APP_VERSION = '([^']*)'").matcher(page);
            Matcher u = Pattern.compile("APP_UPDATE_URL = '([^']*)'").matcher(page);
            version = v.find() ? v.group(1) : "dev";
            updater = new Updater(app, u.find() ? u.group(1) : "", version);
        }
        return updater;
    }

    private JSONObject about() throws JSONException, IOException {
        boolean updates = updater().enabled();
        ActivityManager.MemoryInfo mem = new ActivityManager.MemoryInfo();
        ((ActivityManager) app.getSystemService(android.content.Context.ACTIVITY_SERVICE)).getMemoryInfo(mem);
        return new JSONObject()
            .put("version", version)
            .put("system", "Android")
            .put("osVersion", "Android " + Build.VERSION.RELEASE)
            .put("memory", memoryGb(mem.totalMem))
            .put("updates", updates)
            .put("canInstall", false)
            .put("installed", true);
    }

    /** Phones report a little less than they have (some is kept for the system): round up to the size it's sold as. */
    static double memoryGb(long bytes) {
        double gb = bytes / 1073741824.0;
        double[] sizes = {1, 1.5, 2, 3, 4, 6, 8, 10, 12, 16, 18, 24, 32};
        for (double s : sizes) if (gb <= s) return s;
        return Math.ceil(gb);
    }

    // ---------- replies ----------

    private void reply(int id, int status, JSONObject body) {
        String js = "window.__spiderReply && __spiderReply(" + id + "," + status + "," + JSONObject.quote(body.toString()) + ")";
        app.runOnUiThread(() -> app.web.evaluateJavascript(js, null));
    }

    private static JSONObject error(String message) {
        try { return new JSONObject().put("error", message); } catch (JSONException e) { return new JSONObject(); }
    }

    private static String message(Exception e) {
        return e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName();
    }

    private static final class UnknownEndpoint extends Exception { }
}
