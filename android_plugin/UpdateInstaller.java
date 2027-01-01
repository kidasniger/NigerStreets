package com.godot.game;

import android.app.DownloadManager;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Environment;
import android.provider.Settings;
import android.util.Log;
import androidx.core.content.FileProvider;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;
import java.io.File;
import java.util.HashSet;
import java.util.Set;

/**
 * Plugin Godot v2 « UpdateInstaller », même méthode que NigerStudy :
 * 1) téléchargement par le DownloadManager d'Android (notification système
 *    avec progression, continue même si le jeu passe en arrière-plan) ;
 * 2) installation par l'écran système Android (ACTION_VIEW + FileProvider),
 *    l'écran d'installation habituel que l'utilisateur connaît.
 * Exposé à GDScript sous le nom de singleton « UpdateInstaller ».
 */
public class UpdateInstaller extends GodotPlugin {

    private static final String TAG = "UpdateInstaller";
    private final Godot godot;
    private long downloadId = -1;
    private File downloadFile;

    public UpdateInstaller(Godot godot) {
        super(godot);
        this.godot = godot;
    }

    @Override
    public String getPluginName() {
        return "UpdateInstaller";
    }

    /** Signaux vers GDScript :
     *  download_progress(pourcent) pendant le téléchargement système ;
     *  download_done(succès, chemin) à la fin ;
     *  install_status(statut, message) : -1 = écran d'installation ouvert,
     *  > 0 = échec (2 = autorisation manquante). */
    @Override
    public Set<SignalInfo> getPluginSignals() {
        Set<SignalInfo> signals = new HashSet<>();
        signals.add(new SignalInfo("download_progress", Integer.class));
        signals.add(new SignalInfo("download_done", Boolean.class, String.class));
        signals.add(new SignalInfo("install_status", Integer.class, String.class));
        return signals;
    }

    @UsedByGodot
    public boolean canRequestInstall() {
        Context ctx = godot.getActivity();
        if (ctx == null) return false;
        return ctx.getPackageManager().canRequestPackageInstalls();
    }

    /** Ouvre l'écran Android « Installer des applications inconnues » pour cette appli. */
    @UsedByGodot
    public boolean openUnknownSourceSettings() {
        Context ctx = godot.getActivity();
        if (ctx == null) return false;
        try {
            Intent i = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + ctx.getPackageName()));
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(i);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * Télécharge l'APK avec le DownloadManager d'Android, comme NigerStudy :
     * notification système visible, progression remontée à GDScript, puis
     * signal download_done avec le chemin du fichier téléchargé.
     */
    @UsedByGodot
    public boolean downloadApk(String url, String tag) {
        Context ctx = godot.getActivity();
        if (ctx == null || url == null || url.isEmpty()) return false;
        try {
            File dir = ctx.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
            if (dir == null) return false;
            downloadFile = new File(dir, "NigerStreets-" + tag + ".apk");
            if (downloadFile.exists()) downloadFile.delete();
            DownloadManager manager = ctx.getSystemService(DownloadManager.class);
            DownloadManager.Request request = new DownloadManager.Request(Uri.parse(url))
                .setTitle("Niger Streets " + tag)
                .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                .setDestinationInExternalFilesDir(ctx, Environment.DIRECTORY_DOWNLOADS, downloadFile.getName());
            downloadId = manager.enqueue(request);
            new Thread(() -> watchDownload(ctx.getApplicationContext())).start();
            return true;
        } catch (Exception e) {
            Log.e(TAG, "downloadApk : " + e.getMessage());
            return false;
        }
    }

    private void watchDownload(Context appCtx) {
        DownloadManager manager = appCtx.getSystemService(DownloadManager.class);
        while (true) {
            try {
                Thread.sleep(400);
            } catch (InterruptedException e) {
                return;
            }
            try (Cursor q = manager.query(new DownloadManager.Query().setFilterById(downloadId))) {
                if (q == null || !q.moveToFirst()) {
                    emitSignal("download_done", false, "");
                    return;
                }
                int status = q.getInt(q.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS));
                if (status == DownloadManager.STATUS_SUCCESSFUL) {
                    emitSignal("download_progress", 100);
                    emitSignal("download_done", true, downloadFile.getAbsolutePath());
                    return;
                }
                if (status == DownloadManager.STATUS_FAILED) {
                    emitSignal("download_done", false, "");
                    return;
                }
                long total = q.getLong(q.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES));
                long done = q.getLong(q.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR));
                if (total > 0) {
                    emitSignal("download_progress", (int) (done * 100 / total));
                }
            } catch (Exception e) {
                Log.e(TAG, "watchDownload : " + e.getMessage());
                emitSignal("download_done", false, "");
                return;
            }
        }
    }

    /**
     * Ouvre l'écran d'installation système Android pour l'APK téléchargé,
     * exactement comme NigerStudy (ACTION_VIEW + FileProvider).
     */
    @UsedByGodot
    public boolean installApk(String path) {
        Context ctx = godot.getActivity();
        if (ctx == null) return false;
        File f = new File(path);
        if (!f.exists() || f.length() < 1000000L) {
            Log.e(TAG, "APK introuvable ou trop petit : " + path);
            emitSignal("install_status", 1, "APK introuvable : " + path);
            return false;
        }
        try {
            Intent intent;
            if (!ctx.getPackageManager().canRequestPackageInstalls()) {
                intent = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + ctx.getPackageName()));
                emitSignal("install_status", 2, "Autorisation d'installer manquante");
            } else {
                Uri uri = FileProvider.getUriForFile(ctx, ctx.getPackageName() + ".files", f);
                intent = new Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                emitSignal("install_status", -1, "");
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            ctx.startActivity(intent);
            return true;
        } catch (Exception e) {
            Log.e(TAG, "installApk : " + e.getMessage());
            emitSignal("install_status", 1, String.valueOf(e.getMessage()));
            return false;
        }
    }
}
