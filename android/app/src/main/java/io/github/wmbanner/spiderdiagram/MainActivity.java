package io.github.wmbanner.spiderdiagram;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.webkit.JsResult;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.window.OnBackInvokedDispatcher;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/**
 * Spider Diagram on Android: the same page the launcher serves on a computer, in a WebView. The page's
 * requests to the launcher (/api/...) come here instead, through {@link Bridge}, which does what the
 * launcher does with Android's own file and folder pickers.
 */
public class MainActivity extends Activity {
    /** Android's reserved address for pages an app serves itself: a real https origin, so the page keeps its storage. */
    static final String ORIGIN = "https://appassets.androidplatform.net";
    static final String HOME = ORIGIN + "/";

    static final int PICK_PAGE_FILE = 1;   // a picture for a bubble (the page's own <input type=file>)
    static final int PICK_BRIDGE = 2;      // open / save as / export / add a folder, for the bridge

    WebView web;
    FrameLayout root;
    Bridge bridge;
    private ValueCallback<Uri[]> pageFileCallback;

    @SuppressLint("SetJavaScriptEnabled")
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(0x1a, 0x1c, 0x20));
        web = new WebView(this);
        root.addView(web, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
        setContentView(root);
        keepClearOfBars();

        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setTextZoom(100);   // the page sizes its own text; Android's font size setting would push bubbles out of shape
        s.setSupportMultipleWindows(false);
        bridge = new Bridge(this);
        web.addJavascriptInterface(bridge, "SpiderAndroid");
        web.setWebViewClient(new Client());
        web.setWebChromeClient(new Chrome());

        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::back);
        }
        if (state != null) web.restoreState(state);
        if (state == null || web.getUrl() == null) web.loadUrl(startUrl(getIntent()));
    }

    /** The page, or the page opening the file this was started with (the launcher's #open= address). */
    private String startUrl(Intent intent) {
        Uri file = Intent.ACTION_VIEW.equals(intent.getAction()) ? intent.getData() : null;
        if (file == null) return HOME;
        bridge.opened(file);
        return HOME + "?t=" + System.currentTimeMillis() + "#open=" + Uri.encode(file.toString());
    }

    @Override
    protected void onNewIntent(Intent intent) {   // a file opened while the app was already running
        super.onNewIntent(intent);
        if (Updater.INSTALL_STATUS.equals(intent.getAction())) { installStatus(intent); return; }
        setIntent(intent);
        if (Intent.ACTION_VIEW.equals(intent.getAction()) && intent.getData() != null) web.loadUrl(startUrl(intent));
    }

    /** Android's answer while installing an update: show its "Update this app?" question, or say why it didn't work. */
    @SuppressWarnings("deprecation")   // (the typed getParcelableExtra is Android 13+)
    private void installStatus(Intent intent) {
        int status = intent.getIntExtra(android.content.pm.PackageInstaller.EXTRA_STATUS, android.content.pm.PackageInstaller.STATUS_FAILURE);
        if (status == android.content.pm.PackageInstaller.STATUS_PENDING_USER_ACTION) {
            Intent ask = intent.getParcelableExtra(Intent.EXTRA_INTENT);
            if (ask != null) startActivity(ask);
            return;
        }
        if (status == android.content.pm.PackageInstaller.STATUS_SUCCESS) return;   // (Android closes the app to replace it)
        String why = status == android.content.pm.PackageInstaller.STATUS_FAILURE_ABORTED ? "The update was cancelled."
            : "The update didn't install: " + intent.getStringExtra(android.content.pm.PackageInstaller.EXTRA_STATUS_MESSAGE);
        web.evaluateJavascript("window.updateFailed && updateFailed(" + org.json.JSONObject.quote(why) + ")", null);
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        web.saveState(out);
    }

    @Override
    protected void onDestroy() {
        bridge.shutdown();
        web.destroy();
        super.onDestroy();
    }

    /** Back closes what's open (a menu, a dialog, typing), then goes to the home page, then leaves. */
    private void back() {
        web.evaluateJavascript("typeof spiderBack === 'function' && spiderBack()", handled -> {
            if (!"true".equals(handled)) finish();
        });
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {   // (Android 12 and older; newer ones use the callback above)
        back();
    }

    /** Android 15+ draws apps under the status and navigation bars: pad the page clear of them, and of the keyboard. */
    private void keepClearOfBars() {
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            int l, t, r, b;
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets i = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.ime() | WindowInsets.Type.displayCutout());
                l = i.left; t = i.top; r = i.right; b = i.bottom;
            } else {
                l = insets.getSystemWindowInsetLeft(); t = insets.getSystemWindowInsetTop();
                r = insets.getSystemWindowInsetRight(); b = insets.getSystemWindowInsetBottom();
            }
            v.setPadding(l, t, r, b);
            // Used up here: passed on, the WebView would hand them to the page as env(safe-area-inset-*)
            // and the page would pad for the bars a second time (a gap above the header).
            return Build.VERSION.SDK_INT >= 30 ? WindowInsets.CONSUMED : insets.consumeSystemWindowInsets();
        });
    }

    /** The page's light/dark colour (its theme-color), behind the status and navigation bars, with icons that show up on it. */
    void themeColor(String css) {
        int c;
        try { c = Color.parseColor(css.trim()); } catch (IllegalArgumentException e) { return; }
        root.setBackgroundColor(c);
        boolean light = (Color.red(c) * 299 + Color.green(c) * 587 + Color.blue(c) * 114) / 1000 > 150;
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController w = getWindow().getInsetsController();
            if (w != null) {
                int both = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                w.setSystemBarsAppearance(light ? both : 0, both);
            }
        } else {
            getWindow().setStatusBarColor(c);
            getWindow().setNavigationBarColor(c);
            @SuppressWarnings("deprecation") int flag = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            View d = getWindow().getDecorView();
            //noinspection deprecation
            d.setSystemUiVisibility(light ? d.getSystemUiVisibility() | flag : d.getSystemUiVisibility() & ~flag);
        }
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == PICK_PAGE_FILE && pageFileCallback != null) {
            Uri[] picked = result == RESULT_OK && data != null && data.getData() != null ? new Uri[]{data.getData()} : null;
            pageFileCallback.onReceiveValue(picked);
            pageFileCallback = null;
        } else if (request == PICK_BRIDGE) {
            bridge.picked(result == RESULT_OK && data != null ? data.getData() : null);
        }
    }

    /** Serves the page (with the bridge's script in place of the launcher's), and sends other links to the browser. */
    private class Client extends WebViewClient {
        @Override
        public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest req) {
            Uri u = req.getUrl();
            if (!ORIGIN.equals(u.getScheme() + "://" + u.getHost())) return null;
            String path = u.getPath() == null ? "/" : u.getPath();
            if (!path.equals("/") && !path.equals("/index.html")) return new WebResourceResponse("text/plain", "utf-8", 404, "Not Found", null, new ByteArrayInputStream(new byte[0]));
            try {
                String html = readAsset("index.html").replace("<!--spider-host-->", Bridge.PAGE_SCRIPT);
                return new WebResourceResponse("text/html", "utf-8", new ByteArrayInputStream(html.getBytes(StandardCharsets.UTF_8)));
            } catch (IOException e) {
                return null;
            }
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest req) {
            Uri u = req.getUrl();
            if (ORIGIN.equals(u.getScheme() + "://" + u.getHost())) return false;
            try { startActivity(new Intent(Intent.ACTION_VIEW, u)); } catch (ActivityNotFoundException ignored) { }
            return true;   // links in notes open in the browser, not in place of the app
        }
    }

    private class Chrome extends WebChromeClient {
        @Override
        public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
            if (pageFileCallback != null) pageFileCallback.onReceiveValue(null);
            pageFileCallback = callback;
            Intent i = new Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
            String[] types = params.getAcceptTypes();
            if (types != null && types.length > 0 && !types[0].isEmpty()) i.putExtra(Intent.EXTRA_MIME_TYPES, types);
            try {
                startActivityForResult(i, PICK_PAGE_FILE);
            } catch (ActivityNotFoundException e) {
                pageFileCallback = null;
                return false;
            }
            return true;
        }

        @Override
        public boolean onJsBeforeUnload(WebView view, String url, String message, JsResult result) {
            result.confirm();   // (the page keeps the diagram as it goes, so reopening a file never loses anything)
            return true;
        }
    }

    String readAsset(String name) throws IOException {
        try (InputStream in = getAssets().open(name)) {
            return new String(Bridge.readAll(in), StandardCharsets.UTF_8);
        }
    }
}
