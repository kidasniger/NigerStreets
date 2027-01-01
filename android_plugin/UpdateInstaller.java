package com.godot.game;

import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInstaller;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;
import android.util.Log;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.io.OutputStream;

/**
 * Plugin Godot v2 « UpdateInstaller » : installe un APK déjà téléchargé dans le
 * stockage de l'application, sans navigateur, via PackageInstaller (API Android).
 * Exposé à GDScript sous le nom de singleton « UpdateInstaller ».
 */
public class UpdateInstaller extends GodotPlugin {

    private static final String TAG = "UpdateInstaller";
    private final Godot godot;
    private BroadcastReceiver statusReceiver;

    public UpdateInstaller(Godot godot) {
        super(godot);
        this.godot = godot;
    }

    @Override
    public String getPluginName() {
        return "UpdateInstaller";
    }

    /** Signal vers GDScript : (statut PackageInstaller, message). -1 = confirmation
     *  demandée à l'utilisateur, 0 = installé, > 0 = échec (voir PackageInstaller). */
    @Override
    public Set<SignalInfo> getPluginSignals() {
        Set<SignalInfo> signals = new HashSet<>();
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
     * Lance l'installation de l'APK téléchargé (chemin absolu).
     * La session PackageInstaller affiche la confirmation système Android.
     */
    @UsedByGodot
    public boolean installApk(String path) {
        Context ctx = godot.getActivity();
        if (ctx == null) return false;
        File f = new File(path);
        if (!f.exists() || f.length() < 1000000L) {
            Log.e(TAG, "APK introuvable ou trop petit : " + path);
            return false;
        }
        // Copie de ~100 Mo dans la session : hors du thread Godot, sinon l'interface
        // gèle et Android peut tuer l'application avant la confirmation.
        new Thread(() -> installInBackground(ctx.getApplicationContext(), f)).start();
        return true;
    }

    private void installInBackground(Context appCtx, File f) {
        try {
            PackageInstaller installer = appCtx.getPackageManager().getPackageInstaller();
            // Abandonne les sessions restées ouvertes (tentatives précédentes annulées),
            // sinon Android peut refuser ou empiler les demandes de confirmation.
            List<PackageInstaller.SessionInfo> mine = installer.getMySessions();
            for (PackageInstaller.SessionInfo info : mine) {
                try {
                    installer.abandonSession(info.getSessionId());
                } catch (Exception ignored) {
                }
            }
            int sessionId = installer.createSession(
                new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL));
            PackageInstaller.Session session = installer.openSession(sessionId);
            InputStream input = new FileInputStream(f);
            OutputStream out = session.openWrite("update", 0, f.length());
            byte[] buf = new byte[65536];
            int n;
            while ((n = input.read(buf)) > 0) {
                out.write(buf, 0, n);
            }
            session.fsync(out);
            out.close();
            input.close();
            // Android envoie l'état de l'installation à ce récepteur : quand il demande
            // la confirmation de l'utilisateur, on ouvre la fenêtre système correspondante.
            // Tous les statuts sont aussi remontés à GDScript (signal install_status),
            // pour que les échecs ne soient plus silencieux.
            final String action = appCtx.getPackageName() + ".UPDATE_INSTALL_STATUS";
            statusReceiver = new BroadcastReceiver() {
                @Override
                public void onReceive(Context c, Intent intent) {
                    int status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
                    String message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE);
                    Log.i(TAG, "Statut installation : " + status + " " + message);
                    if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                        Intent confirm;
                        if (Build.VERSION.SDK_INT >= 33) {
                            confirm = intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent.class);
                        } else {
                            confirm = intent.getParcelableExtra(Intent.EXTRA_INTENT);
                        }
                        if (confirm != null) {
                            confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                            try {
                                c.startActivity(confirm);
                            } catch (Exception e) {
                                Log.e(TAG, "Ouverture de la confirmation impossible", e);
                            }
                        }
                        emitSignal("install_status", -1, message == null ? "" : message);
                    } else {
                        try {
                            appCtx.unregisterReceiver(this);
                        } catch (Exception ignored) {
                        }
                        emitSignal("install_status", status, message == null ? "" : message);
                    }
                }
            };
            IntentFilter filter = new IntentFilter(action);
            if (Build.VERSION.SDK_INT >= 33) {
                appCtx.registerReceiver(statusReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
            } else {
                appCtx.registerReceiver(statusReceiver, filter);
            }
            Intent statusIntent = new Intent(action);
            statusIntent.setPackage(appCtx.getPackageName());
            int flags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= 31) {
                flags |= PendingIntent.FLAG_MUTABLE;
            }
            PendingIntent pi = PendingIntent.getBroadcast(appCtx, sessionId, statusIntent, flags);
            session.commit(pi.getIntentSender());
            session.close();
        } catch (Exception e) {
            Log.e(TAG, "Installation impossible", e);
            emitSignal("install_status", PackageInstaller.STATUS_FAILURE,
                e.getMessage() == null ? e.toString() : e.getMessage());
        }
    }
}
