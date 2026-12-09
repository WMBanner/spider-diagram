package io.github.wmbanner.spiderdiagram;

import android.app.PendingIntent;
import android.content.Intent;
import android.content.pm.PackageInstaller;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Updates the app the way the computer versions update themselves: version.json says what's newest, the
 * new APK comes from the GitHub release it names and is checked against its SHA-256, and then Android's
 * own installer puts it in place (asking "Update this app?" first: an app from outside a store can't
 * update without the person's say-so, apart from on newer Android once it installed itself).
 */
final class Updater {
    static final String NAME = "spider-diagram-android.apk";
    static final String INSTALL_STATUS = "io.github.wmbanner.spiderdiagram.INSTALL_STATUS";

    /** The update server couldn't be reached: no internet, most likely. Not a fault, so the page doesn't log it. */
    static final class Offline extends IOException {
        Offline(Throwable cause) { super("Couldn't reach the update server. Are you online?", cause); }
    }

    private final MainActivity app;
    private final String base, version;   // where version.json lives (stamped into the published page), and ours

    Updater(MainActivity app, String base, String version) {
        this.app = app; this.base = base; this.version = version;
    }

    /** Only published builds update: a development build has no update address and says "dev". */
    boolean enabled() { return !base.isEmpty() && !"dev".equals(version); }

    JSONObject check() throws IOException, JSONException {
        if (!enabled()) return new JSONObject().put("available", false);
        JSONObject info = latest();
        String newest = info.optString("version");
        boolean has = !info.optString("android").isEmpty() && info.optJSONObject("sha256") != null && info.getJSONObject("sha256").has(NAME);
        return new JSONObject().put("available", has && newest.compareTo(version) > 0)
            .put("version", newest).put("current", version).put("summary", info.optString("summary"));
    }

    /** Download and check the newest APK, then hand it to Android's installer. */
    JSONObject apply() throws IOException, JSONException {
        if (!enabled()) throw new IOException("Updates are not set up for this copy");
        if (Build.VERSION.SDK_INT >= 26 && !app.getPackageManager().canRequestPackageInstalls()) {
            app.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + app.getPackageName())));
            throw new IOException("Allow Spider Diagram to install updates (in the settings Android just opened), then press Update again.");
        }
        JSONObject info = latest();
        byte[] apk = fetch(info.getString("android"), 100_000_000);
        if (!sha256(apk).equals(info.getJSONObject("sha256").getString(NAME)))
            throw new IOException("The download was damaged; nothing was changed. Try again later");

        PackageInstaller installer = app.getPackageManager().getPackageInstaller();
        PackageInstaller.SessionParams params = new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
        params.setAppPackageName(app.getPackageName());
        if (Build.VERSION.SDK_INT >= 31) params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED);
        int id = installer.createSession(params);
        try (PackageInstaller.Session session = installer.openSession(id)) {
            try (OutputStream out = session.openWrite("app.apk", 0, apk.length)) {
                out.write(apk);
                session.fsync(out);
            }
            // Android answers by starting MainActivity with this action: to ask for confirmation, or to say it failed.
            Intent status = new Intent(app, MainActivity.class).setAction(INSTALL_STATUS);
            int flags = PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0);
            session.commit(PendingIntent.getActivity(app, 0, status, flags).getIntentSender());
        }
        return new JSONObject().put("version", info.getString("version")).put("installing", true);
    }

    private JSONObject latest() throws IOException, JSONException {
        try {
            return new JSONObject(new String(fetch(base + "version.json?t=" + System.currentTimeMillis(), 100_000), StandardCharsets.UTF_8));
        } catch (IOException e) {
            throw new Offline(e);
        }
    }

    private byte[] fetch(String address, int limit) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(address).openConnection();
        c.setConnectTimeout(20000);
        c.setReadTimeout(60000);
        c.setRequestProperty("User-Agent", "Spider Diagram/" + version);
        c.setRequestProperty("Cache-Control", "no-cache");
        try (InputStream in = c.getInputStream()) {   // (follows GitHub's redirect to its download server)
            if (c.getResponseCode() != 200) throw new IOException("The update server said " + c.getResponseCode());
            ByteArrayOutputStream buf = new ByteArrayOutputStream();
            byte[] chunk = new byte[65536];
            for (int n; (n = in.read(chunk)) > 0; ) {
                buf.write(chunk, 0, n);
                if (buf.size() > limit) throw new IOException("That download is far too big; nothing was changed");
            }
            return buf.toByteArray();
        } finally {
            c.disconnect();
        }
    }

    private static String sha256(byte[] data) {
        try {
            StringBuilder hex = new StringBuilder();
            for (byte b : MessageDigest.getInstance("SHA-256").digest(data)) hex.append(String.format("%02x", b));
            return hex.toString();
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }
}
