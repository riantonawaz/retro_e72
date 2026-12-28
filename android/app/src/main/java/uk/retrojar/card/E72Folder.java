package uk.retrojar.card;

import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.util.Log;

import androidx.annotation.Keep;

import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;

// The folder the user picked for the memory card, for the machine's card code (which calls this from its own threads).
// One object serves one pass over the folder: what it has listed it remembers, a listing takes some 10 ms.
// Paths are from the folder down, "" is the folder itself. (Keep: the machine finds the methods by their names.)
@Keep
public final class E72Folder {
    static { System.loadLibrary("e72hw"); }
    private static native void ready();

    private static final class Doc { String id, name; boolean dir; long time, size; }
    private static final String[] COLUMNS = { Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
            Document.COLUMN_LAST_MODIFIED, Document.COLUMN_SIZE };
    private static Context app;

    private final ContentResolver files;
    private final Uri tree;
    private final Doc top;
    private final Map<String, Map<String, Doc>> listed = new HashMap<>();   // folder's id -> its files by name

    public static synchronized void init(Context c) { if (app == null) { app = c.getApplicationContext(); ready(); } }

    private E72Folder(ContentResolver files, Uri tree) throws Exception {
        this.files = files;
        this.tree = tree;
        top = one(DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree)));
        if (top == null || !top.dir) throw new java.io.FileNotFoundException("no folder");
    }

    static E72Folder open(byte[] uri) {
        try { return new E72Folder(app.getContentResolver(), Uri.parse(text(uri))); }
        catch (Exception e) { Log.w("e72", "the card's folder: " + e); return null; }
    }

    // ---- for the app: the right to the folder

    /** Keeps the right to a folder just picked, also after a restart. */
    public static void keep(Context c, Uri tree) {
        c.getContentResolver().takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
    }
    /** Gives back the rights to all folders but this one (null: all). */
    public static void only(Context c, String uri) {
        for (UriPermission p : c.getContentResolver().getPersistedUriPermissions())
            if (!p.getUri().toString().equals(uri))
                try { c.getContentResolver().releasePersistableUriPermission(p.getUri(), (p.isReadPermission() ? Intent.FLAG_GRANT_READ_URI_PERMISSION : 0) | (p.isWritePermission() ? Intent.FLAG_GRANT_WRITE_URI_PERMISSION : 0)); }
                catch (SecurityException e) { Log.w("e72", "release: " + e); }
    }
    /** null: it can be read and written; else what is wrong. */
    public static String problem(Context c, String uri) {
        init(c);
        boolean right = false;
        for (UriPermission p : c.getContentResolver().getPersistedUriPermissions())
            if (p.getUri().toString().equals(uri) && p.isReadPermission() && p.isWritePermission()) right = true;
        if (!right) return "The app no longer has the right to it.";
        E72Folder f = open(uri.getBytes(StandardCharsets.UTF_8));
        return f == null || f.list(new byte[0]) == null ? "It is not there any more, or its storage is out." : null;
    }

    // ---- for the card's code

    private static String text(byte[] b) { return new String(b, StandardCharsets.UTF_8); }
    private Uri uri(Doc d) { return DocumentsContract.buildDocumentUriUsingTree(tree, d.id); }

    private static Doc read(Cursor c) {
        Doc d = new Doc();
        d.id = c.getString(0); d.name = c.getString(1);
        d.dir = Document.MIME_TYPE_DIR.equals(c.getString(2));
        d.time = c.isNull(3) ? 0 : c.getLong(3); d.size = c.isNull(4) ? 0 : c.getLong(4);
        return d;
    }
    private Doc one(Uri u) {
        try (Cursor c = files.query(u, COLUMNS, null, null, null)) { return c != null && c.moveToFirst() ? read(c) : null; }
    }
    private Map<String, Doc> in(Doc dir) {
        Map<String, Doc> m = listed.get(dir.id);
        if (m != null) return m;
        m = new LinkedHashMap<>();
        try (Cursor c = files.query(DocumentsContract.buildChildDocumentsUriUsingTree(tree, dir.id), COLUMNS, null, null, null)) {
            if (c == null) throw new IllegalStateException("no answer");
            while (c.moveToNext()) { Doc d = read(c); if (d.id != null && d.name != null) m.put(d.name, d); }
        }
        listed.put(dir.id, m);
        return m;
    }
    private static Doc named(Map<String, Doc> m, String name) {
        Doc d = m.get(name);
        if (d == null) for (Doc o : m.values()) if (o.name.equalsIgnoreCase(name)) return o;    // (the storage takes them for one)
        return d;
    }
    private Doc find(String path) {
        Doc d = top;
        if (path.isEmpty()) return d;
        for (String n : path.split("/")) { if (d == null || !d.dir) return null; d = named(in(d), n); }
        return d;
    }
    private static String parent(String path) { int k = path.lastIndexOf('/'); return k < 0 ? "" : path.substring(0, k); }
    private static String name(String path) { return path.substring(path.lastIndexOf('/') + 1); }
    private static String line(Doc d) { return (d.dir ? 1 : 0) + " " + d.time + " " + d.size + " " + d.name; }

    byte[] list(byte[] path) {
        try {
            Doc d = find(text(path));
            if (d == null || !d.dir) return null;
            StringBuilder b = new StringBuilder();
            for (Doc o : in(d).values()) if (o.name.indexOf('\n') < 0) b.append(line(o)).append('\n');
            return b.toString().getBytes(StandardCharsets.UTF_8);
        } catch (RuntimeException e) { Log.w("e72", "list: " + e); return null; }
    }

    byte[] stat(byte[] path) {
        Doc d = find(text(path));
        return d == null ? null : line(d).getBytes(StandardCharsets.UTF_8);
    }

    // A new file or folder under this very name (Android gives another one, "a (1)", where it is taken)
    private Doc make(String path, boolean dir) throws Exception {
        Doc p = find(parent(path));
        if (p == null) return null;
        String name = name(path);
        Uri u = DocumentsContract.createDocument(files, uri(p), dir ? Document.MIME_TYPE_DIR : "application/octet-stream", name);
        Doc d = u == null ? null : one(u);
        if (d == null) return null;
        if (!name.equals(d.name)) { DocumentsContract.deleteDocument(files, u); return null; }
        in(p).put(d.name, d);
        return d;
    }

    int file(byte[] path, boolean write) {
        String p = text(path);
        try {
            Doc d = find(p);
            if (write) { if (d != null) remove(path, false); d = make(p, false); }
            if (d == null || d.dir) return -1;
            ParcelFileDescriptor f = files.openFileDescriptor(uri(d), write ? "w" : "r");
            return f == null ? -1 : f.detachFd();
        } catch (Exception e) { Log.w("e72", "open " + (write ? "w: " : "r: ") + e); return -1; }
    }

    boolean mkdir(byte[] path) {
        try { return make(text(path), true) != null; } catch (Exception e) { Log.w("e72", "mkdir: " + e); return false; }
    }

    boolean remove(byte[] path, boolean dir) {
        String p = text(path);
        try {
            Doc d = find(p);
            if (d == null || d == top || d.dir != dir) return false;
            if (dir) { listed.remove(d.id); if (!in(d).isEmpty()) return false; }        // (Android would delete what is in it too)
            boolean ok = DocumentsContract.deleteDocument(files, uri(d));
            if (ok) in(find(parent(p))).remove(d.name);
            return ok;
        } catch (Exception e) { Log.w("e72", "delete: " + e); return false; }
    }

    // FROM is a file just written; TO, when it is there, is deleted first (Android has no renaming onto a file)
    boolean rename(byte[] from, byte[] to) {
        String a = text(from), b = text(to);
        try {
            Doc d = find(a), old = find(b), p = find(parent(b));
            if (d == null || d.dir || p == null || (old != null && (old.dir || !remove(to, false)))) return false;
            Uri u = DocumentsContract.renameDocument(files, uri(d), old != null ? old.name : name(b));
            Doc n = u == null ? null : one(u);
            in(p).remove(d.name);
            if (n == null) return false;
            in(p).put(n.name, n);
            return n.name.equals(old != null ? old.name : name(b));
        } catch (Exception e) { Log.w("e72", "rename: " + e); return false; }
    }
}
