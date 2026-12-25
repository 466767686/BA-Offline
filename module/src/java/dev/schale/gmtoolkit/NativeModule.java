package dev.schale.gmtoolkit;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.widget.CompoundButton;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;

import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.WeakHashMap;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.IXposedHookZygoteInit;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

public class NativeModule implements IXposedHookLoadPackage, IXposedHookZygoteInit {
    private static final String TARGET_PACKAGE = "com.YostarJP.BlueArchive";
    private static final String AGP_PREFS = "ModuleConfig";
    private static final String UI_LOG = "/data/user/0/com.YostarJP.BlueArchive/files/ba_gm_ui.log";

    private static volatile String sModulePath = null;
    private static volatile boolean sHooked = false;
    private static volatile boolean sUiHooked = false;
    private static volatile SurfaceView sOverlay = null;
    private static final WeakHashMap<Dialog, Boolean> sEnhancedDialogs = new WeakHashMap<>();

    public static native void nativeSurfaceCreated(Surface surface);
    public static native void nativeSurfaceChanged(int w, int h);
    public static native void nativeSurfaceDestroyed();
    public static native boolean nativeTouch(int action, float x, float y);
    public static native void nativeOnResume();

    @Override
    public void initZygote(StartupParam startupParam) throws Throwable {
        sModulePath = startupParam.modulePath;
    }

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lpparam) throws Throwable {
        if (lpparam == null) return;
        if (!TARGET_PACKAGE.equals(lpparam.packageName)) return;
        try { System.loadLibrary("ba_mod"); } catch (Throwable ignored) {}
        if (sHooked) return;
        sHooked = true;
        try {
            XposedBridge.hookAllMethods(Activity.class, "onResume", new Hook());
        } catch (Throwable ignored) {}
        try {
            if (!sUiHooked) {
                sUiHooked = true;
                XposedBridge.hookAllMethods(Dialog.class, "show", new DialogHook());
            }
        } catch (Throwable ignored) {}
    }

    public static final class Hook extends XC_MethodHook {
        @Override
        protected void afterHookedMethod(MethodHookParam param) throws Throwable {
            try { nativeOnResume(); } catch (Throwable ignored) {}
            try {
                Activity act = (Activity) param.thisObject;
                attachOverlay(act);
            } catch (Throwable t) {
            }
        }
    }

    /** Restyle the AnimeGamesProxy dialogs that are injected into the game process. */
    public static final class DialogHook extends XC_MethodHook {
        @Override
        protected void afterHookedMethod(MethodHookParam param) throws Throwable {
            try {
                Object self = param.thisObject;
                if (!(self instanceof Dialog)) return;
                final Dialog dialog = (Dialog) self;
                if (dialog.getWindow() == null) return;
                final View decor = dialog.getWindow().getDecorView();
                if (decor == null) return;
                final Runnable task = new Runnable() {
                    @Override public void run() {
                        try { enhanceAgpDialog(dialog); } catch (Throwable ignored) {}
                    }
                };
                decor.postDelayed(task, 250L);
                decor.postDelayed(task, 1100L);
            } catch (Throwable ignored) {
            }
        }
    }

    private static void uiLog(String msg) {
        try {
            FileOutputStream fos = new FileOutputStream(UI_LOG, true);
            fos.write((msg + "\n").getBytes(StandardCharsets.UTF_8));
            fos.close();
        } catch (Throwable ignored) {
        }
    }

    private static void collectTexts(View view, List<String> out) {
        if (view == null || out.size() >= 40) return;
        if (view instanceof TextView) {
            CharSequence cs = ((TextView) view).getText();
            if (cs != null) {
                String s = cs.toString();
                if (s.length() > 60) s = s.substring(0, 60);
                if (s.length() > 0) out.add(s);
            }
        }
        if (view instanceof ViewGroup) {
            ViewGroup vg = (ViewGroup) view;
            for (int i = 0; i < vg.getChildCount() && out.size() < 40; i++) {
                collectTexts(vg.getChildAt(i), out);
            }
        }
    }

    private static boolean isAgpDialog(List<String> texts) {
        for (String t : texts) {
            if (t == null) continue;
            if (t.contains("悬浮球") || t.contains("代理设置") || t.contains("代理服务器设置")
                    || t.contains("配置管理") || t.contains("AnimeGamesProxy")
                    || t.contains("Enable Proxy") || t.contains("绕过SSL")) {
                return true;
            }
        }
        return false;
    }

    private static void enhanceAgpDialog(Dialog dialog) {
        if (dialog == null) return;
        if (sEnhancedDialogs.containsKey(dialog)) return;
        Window window = dialog.getWindow();
        if (window == null) return;
        View decor = window.getDecorView();
        if (decor == null) return;
        List<String> texts = new ArrayList<>();
        collectTexts(decor, texts);
        boolean match = isAgpDialog(texts);
        if (match) {
            uiLog("dialog " + dialog.getClass().getName() + " -> " + texts.toString());
            sEnhancedDialogs.put(dialog, Boolean.TRUE);
            try {
                Context ctx = dialog.getContext();
                View panel = buildProxyPanel(ctx, dialog);
                dialog.setContentView(panel);
                window.setBackgroundDrawable(new ColorDrawable(0));
                DisplayMetrics dm = ctx.getResources().getDisplayMetrics();
                int width = Math.min((int) (dm.widthPixels * 0.42f), (int) (380 * dm.density));
                window.setLayout(width, ViewGroup.LayoutParams.WRAP_CONTENT);
                window.setGravity(Gravity.CENTER);
                uiLog("enhanced " + dialog.getClass().getName());
            } catch (Throwable t) {
                uiLog("enhance failed: " + t);
            }
        }
    }

    private static GradientDrawable rounded(int color, float radius, int strokeWidth, int strokeColor) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(radius);
        if (strokeWidth > 0) d.setStroke(strokeWidth, strokeColor);
        return d;
    }

    private static void addToggleRow(final Context ctx, LinearLayout parent, final SharedPreferences sp,
                                     float scale, final String key, String title, String desc, boolean def) {
        LinearLayout row = new LinearLayout(ctx);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        int padH = (int) (16 * scale), padV = (int) (11 * scale);
        row.setPadding(padH, padV, (int) (10 * scale), padV);
        row.setBackground(rounded(0xFF132039, 12 * scale, Math.max(1, (int) scale), 0xFF223A5C));
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
        rlp.topMargin = (int) (9 * scale);
        row.setLayoutParams(rlp);

        LinearLayout left = new LinearLayout(ctx);
        left.setOrientation(LinearLayout.VERTICAL);
        row.addView(left, new LinearLayout.LayoutParams(0, -2, 1f));

        TextView name = new TextView(ctx);
        name.setText(title);
        name.setTextColor(0xFFEAF2FF);
        name.setTypeface(Typeface.DEFAULT_BOLD);
        name.setTextSize(TypedValue.COMPLEX_UNIT_PX, 31 * scale);
        left.addView(name);

        TextView sub = new TextView(ctx);
        sub.setText(desc);
        sub.setTextColor(0xFF8FA3C2);
        sub.setTextSize(TypedValue.COMPLEX_UNIT_PX, 21 * scale);
        sub.setPadding(0, (int) (2 * scale), 0, 0);
        left.addView(sub);

        Switch sw = new Switch(ctx);
        sw.setShowText(false);
        sw.setText("");
        int[][] states = new int[][] { new int[]{ android.R.attr.state_checked }, new int[]{} };
        sw.setTrackTintList(new ColorStateList(states, new int[]{ 0xFF4A9DFF, 0xFF2A3A55 }));
        sw.setThumbTintList(new ColorStateList(states, new int[]{ 0xFFFFFFFF, 0xFFC2D0E4 }));
        sw.setChecked(sp.getBoolean(key, def));
        sw.setOnCheckedChangeListener(new CompoundButton.OnCheckedChangeListener() {
            @Override public void onCheckedChanged(CompoundButton buttonView, boolean isChecked) {
                try { sp.edit().putBoolean(key, isChecked).apply(); } catch (Throwable ignored) {}
            }
        });
        row.addView(sw);
        parent.addView(row);
    }

    private static View buildProxyPanel(final Context ctx, final Dialog dialog) {
        final SharedPreferences sp = ctx.getSharedPreferences(AGP_PREFS, Context.MODE_PRIVATE);
        DisplayMetrics dm = ctx.getResources().getDisplayMetrics();
        float scale = dm.heightPixels / 1440.0f;
        if (scale < 0.75f) scale = 0.75f;
        int pad = (int) (22 * scale);

        LinearLayout root = new LinearLayout(ctx);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, pad, pad, pad);
        root.setBackground(rounded(0xFF0B1220, 20 * scale, Math.max(1, (int) (1.5f * scale)), 0xFF2E5FA8));

        TextView title = new TextView(ctx);
        title.setText("ANIME GAMES PROXY");
        title.setTextColor(0xFF5FB0FF);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextSize(TypedValue.COMPLEX_UNIT_PX, 40 * scale);
        root.addView(title);

        TextView sub = new TextView(ctx);
        sub.setText("Blue Archive offline proxy panel");
        sub.setTextColor(0xFF93A7C7);
        sub.setTextSize(TypedValue.COMPLEX_UNIT_PX, 24 * scale);
        LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(-2, -2);
        slp.topMargin = (int) (2 * scale);
        root.addView(sub, slp);

        TextView srv = new TextView(ctx);
        srv.setText("SERVER  " + sp.getString("Server", "http://127.0.0.1:5000"));
        srv.setTextColor(0xFF7C93B5);
        srv.setTextSize(TypedValue.COMPLEX_UNIT_PX, 20 * scale);
        LinearLayout.LayoutParams srvlp = new LinearLayout.LayoutParams(-2, -2);
        srvlp.topMargin = (int) (8 * scale);
        root.addView(srv, srvlp);

        addToggleRow(ctx, root, sp, scale, "isProxyEnabled", "Enable Proxy",
                "Redirect game requests to the local private server", true);
        addToggleRow(ctx, root, sp, scale, "SSLCertBypass", "Bypass SSL Verification",
                "Accept the local mitmproxy certificate", true);
        addToggleRow(ctx, root, sp, scale, "shouldBypassNetworkCheck", "Disable Network Check",
                "Allow the game to run fully offline", true);
        addToggleRow(ctx, root, sp, scale, "DisableVerifySign", "Disable NetworkConfig Check",
                "Skip response signature validation", true);
        addToggleRow(ctx, root, sp, scale, "isBypassACEDetectionEnabled", "Bypass ACE Detection",
                "Reduce anti-cheat detection of LSPosed hooks", true);

        TextView note = new TextView(ctx);
        note.setText("Changes are saved immediately; restart the game to apply");
        note.setTextColor(0xFFF0C069);
        note.setTextSize(TypedValue.COMPLEX_UNIT_PX, 21 * scale);
        LinearLayout.LayoutParams nlp = new LinearLayout.LayoutParams(-2, -2);
        nlp.topMargin = (int) (12 * scale);
        root.addView(note, nlp);

        TextView close = new TextView(ctx);
        close.setText("Done");
        close.setGravity(Gravity.CENTER);
        close.setTextColor(0xFFFFFFFF);
        close.setTypeface(Typeface.DEFAULT_BOLD);
        close.setTextSize(TypedValue.COMPLEX_UNIT_PX, 30 * scale);
        close.setPadding(0, (int) (14 * scale), 0, (int) (14 * scale));
        close.setBackground(rounded(0xFF2F7FE8, 12 * scale, 0, 0));
        close.setClickable(true);
        close.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                try { dialog.dismiss(); } catch (Throwable ignored) {}
            }
        });
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-1, -2);
        clp.topMargin = (int) (12 * scale);
        root.addView(close, clp);
        return root;
    }

    private static void attachOverlay(final Activity act) {
        if (sOverlay != null) return;
        SurfaceView sv = new SurfaceView(act);
        sv.setZOrderOnTop(true);
        sv.getHolder().setFormat(PixelFormat.TRANSLUCENT);
        sv.getHolder().addCallback(new SurfaceHolder.Callback() {
            @Override public void surfaceCreated(SurfaceHolder holder) {
                try { nativeSurfaceCreated(holder.getSurface()); } catch (Throwable ignored) {}
            }
            @Override public void surfaceChanged(SurfaceHolder holder, int format, int w, int h) {
                try { nativeSurfaceChanged(w, h); } catch (Throwable ignored) {}
            }
            @Override public void surfaceDestroyed(SurfaceHolder holder) {
                try { nativeSurfaceDestroyed(); } catch (Throwable ignored) {}
            }
        });
        sv.setOnTouchListener(new View.OnTouchListener() {
            @Override public boolean onTouch(View v, MotionEvent event) {
                int action = event.getActionMasked();
                int a = -1;
                if (action == MotionEvent.ACTION_DOWN) a = 0;
                else if (action == MotionEvent.ACTION_UP) a = 2;
                else if (action == MotionEvent.ACTION_MOVE) a = 1;
                else return false;
                try {
                    return nativeTouch(a, event.getX(), event.getY());
                } catch (Throwable t) {
                    return false;
                }
            }
        });
        try {
            ViewGroup decor = (ViewGroup) act.getWindow().getDecorView();
            decor.addView(sv, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            sOverlay = sv;
        } catch (Throwable ignored) {}
    }
}
