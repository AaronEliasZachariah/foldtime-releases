package org.webacceptance.siteprobe;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import org.json.JSONArray;
import org.json.JSONObject;

public class AndroidProbe extends Activity {
    private final String[] targets = {"https://clock.aeliasz.com/", "https://foldtime.aeliasz.com/",
        "https://modus.aeliasz.com/?demo=framed", "https://modus.aeliasz.com/?demo=background"};
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final JSONArray completed = new JSONArray();
    private WebView browser;
    private int index = 0;
    private String script;
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        try (InputStream input=getAssets().open("web-checks.js")) {
            script = new String(input.readAllBytes(), StandardCharsets.UTF_8);
        } catch(Exception error) { finishCheck(false,error.toString()); return; }
        browser = new WebView(this);
        setContentView(browser);
        browser.getSettings().setJavaScriptEnabled(true);
        browser.getSettings().setDomStorageEnabled(true);
        browser.getSettings().setUseWideViewPort(true);
        browser.setWebViewClient(new WebViewClient() {
            @Override public void onPageFinished(WebView view,String url) {
                if (!targets[index].equals(url)) { finishCheck(false,"Unexpected page: "+url); return; }
                view.evaluateJavascript(script, ignored -> poll(0));
            }
        });
        browser.loadUrl(targets[index]);
    }
    private void poll(int attempt) {
        if (attempt >= 200) { finishCheck(false, "Timeout on "+targets[index]); return; }
        browser.evaluateJavascript("window.deviceCheck || null", raw -> {
            if (raw == null || raw.equals("null")) { handler.postDelayed(() -> poll(attempt+1),250); return; }
            try {
                JSONObject result = new JSONObject(raw);
                result.put("page", targets[index]);
                completed.put(result);
                if (!result.getBoolean("ok")) { finishCheck(false,"Web checks failed"); return; }
                if (++index == targets.length) { finishCheck(true,"All four public pages passed"); return; }
                browser.loadUrl(targets[index]);
            } catch(Exception error) { finishCheck(false,error.toString()); }
        });
    }
    private void finishCheck(boolean ok, String message) {
        try {
            JSONObject report = new JSONObject().put("ok",ok).put("message",message).put("results",completed)
                .put("webview",WebView.getCurrentWebViewPackage().versionName)
                .put("sdk",android.os.Build.VERSION.SDK_INT).put("model",android.os.Build.MODEL);
            File tmp = new File(getFilesDir(),"report.tmp");
            try(FileOutputStream out = new FileOutputStream(tmp)) { out.write(report.toString(2).getBytes(StandardCharsets.UTF_8)); }
            if (!tmp.renameTo(new File(getFilesDir(),"result.json"))) throw new IllegalStateException("Could not save results");
        } catch(Exception error) { throw new RuntimeException(error); }
    }
}
