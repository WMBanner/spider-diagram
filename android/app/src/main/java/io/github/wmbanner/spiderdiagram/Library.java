package io.github.wmbanner.spiderdiagram;

import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.provider.OpenableColumns;
import android.text.Html;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The homepage's library (library() and summarize() in spider-diagram.py): .spider files in the folders you've
 * added (Android folder permissions, so any folder the Files app can reach, synced ones included) plus ones
 * you've opened or saved lately. Android's addresses are long and unreadable, so the list also gives the page
 * "labels" to show instead (Documents/School rather than content://…).
 */
class Library {
    private static final Set<String> SKIP_DIRS = new HashSet<>(Arrays.asList("node_modules", "__pycache__", "venv", "site-packages", "Trash"));
    private static final int MAX_DEPTH = 6, MAX_FILES = 3000, MAX_RECENT = 100;
    private static final String[] PREVIEW_KEYS = {"text", "x", "y", "parent", "kind", "color", "order", "collapsed", "bold", "italic", "size", "shape", "fill", "imgSize", "line"};
    private static final String PLACEHOLDER_IMG = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGM4cuQIAAThAmF5VWbpAAAAAElFTkSuQmCC";
    private static final int RW = Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;

    private final Context ctx;
    private final ContentResolver cr;
    private final SharedPreferences prefs;
    private final Map<String, Object[]> summaries = new ConcurrentHashMap<>();   // address -> {"mtime:size", summary}
    private final File cache;   // the last list, shown at once next time while a fresh one is made

    Library(Context ctx) {
        this.ctx = ctx;
        this.cr = ctx.getContentResolver();
        this.prefs = ctx.getSharedPreferences("library", Context.MODE_PRIVATE);
        this.cache = new File(ctx.getCacheDir(), "library.json");
    }

    // ---------- folders and recent files ----------

    private List<String> stored(String key) {
        List<String> out = new ArrayList<>();
        try {
            JSONArray a = new JSONArray(prefs.getString(key, "[]"));
            for (int i = 0; i < a.length(); i++) out.add(a.getString(i));
        } catch (JSONException ignored) { }
        return out;
    }

    private void store(String key, List<String> list) {
        prefs.edit().putString(key, new JSONArray(list).toString()).apply();
    }

    synchronized void addFolder(Uri tree) {
        keep(tree, true);
        List<String> folders = stored("folders");
        if (!folders.contains(tree.toString())) folders.add(tree.toString());
        store("folders", folders);
    }

    synchronized void removeFolder(String tree) {
        List<String> folders = stored("folders");
        folders.remove(tree);
        store("folders", folders);
        let(Uri.parse(tree));
    }

    /** A file you've opened or saved, so the homepage lists it wherever it lives. */
    synchronized void remember(Uri u) {
        List<String> recent = stored("recent");
        String same = sameFile(u);
        recent.removeIf(r -> r.equals(u.toString()) || same != null && same.equals(sameFile(Uri.parse(r))));
        recent.add(0, u.toString());
        while (recent.size() > MAX_RECENT) let(Uri.parse(recent.remove(recent.size() - 1)));
        store("recent", recent);
    }

    /** Keeps permission to a file or folder after the app closes (Android otherwise forgets it). */
    void keep(Uri u, boolean write) {
        try {
            cr.takePersistableUriPermission(u, write ? RW : Intent.FLAG_GRANT_READ_URI_PERMISSION);
        } catch (SecurityException e) {
            if (write) try { cr.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION); } catch (SecurityException ignored) { }
        }
    }

    /** Gives a permission back, unless something else still in the library needs it. */
    private void let(Uri u) {
        if (stored("folders").contains(u.toString()) || stored("recent").contains(u.toString())) return;
        try { cr.releasePersistableUriPermission(u, RW); } catch (SecurityException e) {
            try { cr.releasePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION); } catch (SecurityException ignored) { }
        }
    }

    /** One file can have several addresses (through a folder, or picked on its own): this is the same for all of them. */
    private static String sameFile(Uri u) {
        try {
            return isDocument(u) ? u.getAuthority() + "|" + DocumentsContract.getDocumentId(u) : null;
        } catch (RuntimeException e) {
            return null;
        }
    }

    private static boolean isTreeDocument(Uri u) {
        List<String> seg = u.getPathSegments();
        return seg.size() >= 4 && "tree".equals(seg.get(0)) && "document".equals(seg.get(2));
    }

    /** A real document (content://…/document/ID, or the same through a folder), not some app's own copy. */
    private static boolean isDocument(Uri u) {
        List<String> seg = u.getPathSegments();
        return "content".equals(u.getScheme()) && (seg.size() == 2 && "document".equals(seg.get(0)) || isTreeDocument(u));
    }

    private synchronized void forget(List<String> gone) {   // recent files that were deleted or can't be reached any more
        List<String> recent = stored("recent");
        if (recent.removeAll(gone)) store("recent", recent);
    }

    /** The list as it was last time, or null. */
    String cached() {
        try (InputStream in = new java.io.FileInputStream(cache)) {
            java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
            byte[] buf = new byte[65536];
            for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
            return out.toString("UTF-8");
        } catch (IOException e) {
            return null;
        }
    }

    private boolean allowed(Uri u) {
        for (UriPermission p : cr.getPersistedUriPermissions()) if (p.getUri().equals(u) && p.isReadPermission()) return true;
        return false;
    }

    // ---------- the list ----------

    private static final class Found {
        final Uri uri; final String name, folder; final long mtime, size;
        Found(Uri uri, String name, String folder, long mtime, long size) {
            this.uri = uri; this.name = name; this.folder = folder; this.mtime = mtime; this.size = size;
        }
    }

    /** Not synchronized: on a cloud folder this can take a long time, and opening or saving mustn't wait for it. */
    JSONObject list() throws JSONException {
        Map<String, Found> found = new LinkedHashMap<>();
        JSONObject labels = new JSONObject();
        List<String> folders = stored("folders");
        JSONArray shownFolders = new JSONArray();
        for (String f : folders) {
            Uri tree = Uri.parse(f);
            String label = folderLabel(tree);
            labels.put(f, label);
            shownFolders.put(f);
            if (!allowed(tree)) continue;
            try {
                scan(tree, DocumentsContract.getTreeDocumentId(tree), label, 0, found);
            } catch (RuntimeException ignored) { }   // (a folder on a card that's been taken out, say)
        }
        Set<String> seen = new HashSet<>();
        for (String k : found.keySet()) { String same = sameFile(Uri.parse(k)); if (same != null) seen.add(same); }
        List<String> gone = new ArrayList<>();
        for (String r : stored("recent")) {
            if (found.containsKey(r)) continue;
            Uri u = Uri.parse(r);
            String same = sameFile(u);
            if (same != null && seen.contains(same)) continue;   // already listed through a library folder
            Found f = describe(u);
            if (f == null) { gone.add(r); continue; }   // deleted, moved, or no longer allowed
            if (same != null) seen.add(same);
            found.put(r, f);
        }
        if (!gone.isEmpty()) forget(gone);

        List<JSONObject> files = new ArrayList<>();
        for (Found f : found.values()) {
            JSONObject s;
            try { s = summarize(f); } catch (IOException | JSONException | RuntimeException e) { continue; }
            if (s == null) continue;
            files.add(s);
            labels.put(f.uri.toString(), f.folder.isEmpty() ? f.name : f.folder + "/" + f.name);
        }
        files.sort((a, b) -> Double.compare(b.optDouble("mtime"), a.optDouble("mtime")));
        JSONObject list = new JSONObject().put("folders", shownFolders).put("home", "").put("files", new JSONArray(files)).put("labels", labels);
        try (FileOutputStream out = new FileOutputStream(cache)) {
            out.write(list.toString().getBytes(StandardCharsets.UTF_8));
        } catch (IOException ignored) { }   // (only a speed-up)
        return list;
    }

    private void scan(Uri tree, String dirId, String label, int depth, Map<String, Found> found) {
        Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, dirId);
        String[] cols = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_SIZE};
        List<String[]> dirs = new ArrayList<>();
        try (Cursor c = cr.query(children, cols, null, null, null)) {
            if (c == null) return;
            while (c.moveToNext() && found.size() < MAX_FILES) {
                String id = c.getString(0), name = c.getString(1), mime = c.getString(2);
                if (name == null || name.startsWith(".")) continue;
                if (Document.MIME_TYPE_DIR.equals(mime)) {
                    if (depth + 1 < MAX_DEPTH && !SKIP_DIRS.contains(name)) dirs.add(new String[]{id, name});
                } else if (name.endsWith(".spider")) {
                    Uri u = DocumentsContract.buildDocumentUriUsingTree(tree, id);
                    found.put(u.toString(), new Found(u, name, label, c.isNull(3) ? 0 : c.getLong(3), c.isNull(4) ? 0 : c.getLong(4)));
                }
            }
        }
        for (String[] d : dirs) scan(tree, d[0], label + "/" + d[1], depth + 1, found);
    }

    /** Name, folder, time and size of a single file, or null if it can't be reached any more. */
    private Found describe(Uri u) {
        try (Cursor c = cr.query(u, new String[]{OpenableColumns.DISPLAY_NAME, Document.COLUMN_LAST_MODIFIED, OpenableColumns.SIZE}, null, null, null)) {
            if (c == null || !c.moveToFirst()) return null;
            int lm = c.getColumnIndex(Document.COLUMN_LAST_MODIFIED);
            long mtime = lm >= 0 && !c.isNull(lm) ? c.getLong(lm) : 0;
            return new Found(u, c.getString(0), fileFolder(u), mtime, c.isNull(2) ? 0 : c.getLong(2));
        } catch (RuntimeException e) {
            return null;
        }
    }

    String name(Uri u) {
        try (Cursor c = cr.query(u, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (c != null && c.moveToFirst() && c.getString(0) != null) return c.getString(0);
        } catch (RuntimeException ignored) { }
        String last = u.getLastPathSegment();
        return last == null ? "diagram.spider" : last.substring(last.lastIndexOf('/') + 1);
    }

    // ---------- readable names ----------

    private static final String STORAGE = "com.android.externalstorage.documents";

    /** "Documents/School" for a folder on the phone, "SD card/…" on a card, or the folder's own name elsewhere (Drive, Nextcloud…). */
    private String folderLabel(Uri tree) {
        String id;
        try { id = DocumentsContract.getTreeDocumentId(tree); } catch (RuntimeException e) { return tree.toString(); }
        if (STORAGE.equals(tree.getAuthority())) return storagePath(id);
        try {
            return name(DocumentsContract.buildDocumentUriUsingTree(tree, id));
        } catch (RuntimeException e) {
            return id;
        }
    }

    /** A readable name for where a file is, for messages like "Saved documents/test.spider". */
    String label(Uri u) {
        String name = name(u);
        if (!isDocument(u)) {   // another app's own copy, not a real document
            String app = appName(u.getAuthority());
            return app == null ? name : name + " (a copy from " + app + ")";
        }
        String id;
        try { id = DocumentsContract.getDocumentId(u); } catch (RuntimeException e) { return name; }
        for (String f : stored("folders")) {   // inside a library folder: that folder's name, then the path from there
            Uri tree = Uri.parse(f);
            if (!u.getAuthority().equals(tree.getAuthority())) continue;
            String root;
            try { root = DocumentsContract.getTreeDocumentId(tree); } catch (RuntimeException e) { continue; }
            if (id.startsWith(root + "/")) return folderLabel(tree) + "/" + id.substring(root.length() + 1);
        }
        String folder = fileFolder(u);
        if (!folder.isEmpty()) return folder + "/" + name;
        String app = appName(u.getAuthority());
        return app == null ? name : app + "/" + name;
    }

    private String appName(String authority) {
        try {
            android.content.pm.ProviderInfo p = ctx.getPackageManager().resolveContentProvider(authority, 0);
            return p == null ? null : p.applicationInfo.loadLabel(ctx.getPackageManager()).toString();
        } catch (RuntimeException e) {
            return null;
        }
    }

    /** The folder a lone file is in, where Android says (files on the phone itself); otherwise nothing. */
    private String fileFolder(Uri u) {
        if (!STORAGE.equals(u.getAuthority())) return "";
        try {
            String path = storagePath(DocumentsContract.getDocumentId(u));
            int slash = path.lastIndexOf('/');
            return slash < 0 ? "" : path.substring(0, slash);
        } catch (RuntimeException e) {
            return "";
        }
    }

    private static String storagePath(String id) {   // "primary:Documents/School" -> "Documents/School"
        int colon = id.indexOf(':');
        String volume = colon < 0 ? id : id.substring(0, colon), rest = colon < 0 ? "" : id.substring(colon + 1);
        String base = "primary".equals(volume) ? "Phone" : "SD card";
        return rest.isEmpty() ? base : ("primary".equals(volume) ? rest : base + "/" + rest);
    }

    static String mimeFor(String kind) {
        switch (kind) {
            case "png": return "image/png";
            case "md": return "text/markdown";
            case "txt": return "text/plain";
            case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
            case "zip": return "application/zip";
            default: return "application/octet-stream";
        }
    }

    // ---------- summaries (summarize() in spider-diagram.py) ----------

    private JSONObject summarize(Found f) throws IOException, JSONException {
        String key = f.mtime + ":" + f.size, path = f.uri.toString();
        Object[] cached = summaries.get(path);
        if (cached != null && cached[0].equals(key)) return (JSONObject) cached[1];
        String text;
        try (InputStream in = cr.openInputStream(f.uri)) {
            if (in == null) return null;
            text = new String(Bridge.readAll(in), StandardCharsets.UTF_8);
        }
        JSONObject data = new JSONObject(text);
        // Version 3+ keeps bubbles under "bubbles" (several main ideas possible); older files under "nodes"
        // with bubble 0 as the one centre. The app itself upgrades files; here we only need to read them.
        String keyName = data.opt("bubbles") instanceof JSONObject ? "bubbles" : "nodes";
        JSONObject nodes = data.optJSONObject(keyName);
        if (nodes == null || nodes.length() == 0 || (keyName.equals("nodes") && nodes.optJSONObject("0") == null)) return null;

        List<String> texts = new ArrayList<>();
        JSONObject preview = new JSONObject();
        int withNotes = 0;
        List<String> keys = new ArrayList<>();
        for (Iterator<String> it = nodes.keys(); it.hasNext(); ) keys.add(it.next());
        for (String k : keys) {
            JSONObject n = nodes.optJSONObject(k);
            if (n == null) continue;
            if (n.opt("text") instanceof String) texts.add(n.getString("text"));
            String notes = n.opt("notes") instanceof String ? n.getString("notes") : "";
            String noteText = stripHtml(notes);
            if (!noteText.isEmpty()) texts.add(noteText);
            JSONObject pn = new JSONObject();
            for (String pk : PREVIEW_KEYS) if (n.has(pk)) pn.put(pk, n.get(pk));
            JSONObject img = n.optJSONObject("img");
            if (img != null) pn.put("img", new JSONObject().put("src", PLACEHOLDER_IMG).put("w", img.opt("w") == null ? 4 : img.get("w")).put("h", img.opt("h") == null ? 3 : img.get("h")));
            if (!noteText.isEmpty() || notes.contains("<img") || notes.contains("<table")) {
                pn.put("notes", "<p>notes</p>");
                withNotes++;
            }
            preview.put(k, pn);
        }

        List<JSONObject> mains = new ArrayList<>();
        if (keyName.equals("nodes")) mains.add(nodes.getJSONObject("0"));
        else {
            List<String> sorted = new ArrayList<>(keys);
            sorted.sort((a, b) -> {
                int c = Double.compare(orderOf(nodes.optJSONObject(a), a), orderOf(nodes.optJSONObject(b), b));
                return c != 0 ? c : a.compareTo(b);
            });
            for (String k : sorted) {
                JSONObject n = nodes.optJSONObject(k);
                if (n != null && n.isNull("parent") && !"free".equals(n.opt("kind"))) mains.add(n);
            }
        }
        List<String> names = new ArrayList<>();
        for (JSONObject m : mains) {
            Object t = m.opt("text");
            names.add(t instanceof String && !((String) t).trim().isEmpty() ? oneLine((String) t) : "Untitled");
        }
        String title;
        if (data.opt("title") instanceof String && !data.getString("title").trim().isEmpty()) {
            title = oneLine(data.getString("title"));
            if (title.length() > 200) title = title.substring(0, 200);
        } else if (names.isEmpty()) {
            title = f.name.endsWith(".spider") ? f.name.substring(0, f.name.length() - 7) : f.name;
        } else if (names.size() == 1) {
            title = names.get(0);
        } else if (names.size() <= 3) {   // matches docTitle() in the app
            title = String.join(", ", names.subList(0, names.size() - 1)) + " and " + names.get(names.size() - 1);
        } else {
            title = names.get(0) + ", " + names.get(1) + " and " + (names.size() - 2) + " more";
        }

        JSONObject links = data.optJSONObject("links") != null ? data.getJSONObject("links") : new JSONObject();
        JSONObject p = new JSONObject().put(keyName, preview).put("links", links)
            .put("settings", data.opt("settings") != null ? data.get("settings") : new JSONObject())
            .put("nextId", data.opt("nextId") != null ? data.get("nextId") : 1);
        for (String k : new String[]{"format", "version"}) if (data.has(k)) p.put(k, data.get(k));
        String all = String.join("\n", texts);
        JSONObject summary = new JSONObject()
            .put("path", path).put("name", f.name).put("folder", f.folder).put("mtime", f.mtime / 1000.0).put("bytes", f.size)
            .put("title", title).put("count", preview.length()).put("notes", withNotes).put("mains", Math.max(1, mains.size()))
            .put("links", links.length()).put("text", all.length() > 50000 ? all.substring(0, 50000) : all).put("preview", p);
        summaries.put(path, new Object[]{key, summary});
        return summary;
    }

    private static double orderOf(JSONObject n, String k) {
        Object o = n == null ? null : n.opt("order");
        if (o instanceof Number) return ((Number) o).doubleValue();
        return k.matches("\\d+") ? Double.parseDouble(k) : 0;
    }

    private static String oneLine(String s) {
        return s.trim().replaceAll("\\s+", " ");
    }

    /** Notes as plain text: block tags become spaces, inline ones (bold, links…) just disappear. */
    private static String stripHtml(String html) {
        String s = html.replaceAll("(?i)</?(p|div|li|h\\d|br|tr|td|th|blockquote|pre|hr|ul|ol|table)\\b[^>]*>", " ").replaceAll("<[^>]+>", "");
        if (s.contains("&")) s = Html.fromHtml(s.replace("<", "&lt;"), Html.FROM_HTML_MODE_LEGACY).toString();
        return s.replaceAll("\\s+", " ").trim();
    }
}
