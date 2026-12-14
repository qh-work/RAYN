package com.qhwork.rayn;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.webkit.CookieManager;
import android.webkit.GeolocationPermissions;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

/** The signed APK is the complete application origin. Only weather data is fetched remotely. */
public final class MainActivity extends Activity {
    private static final int LOCATION_REQUEST = 47;
    private static final int NIGHT = 0xff0d213a;
    private WebView browser;
    private FrameLayout surface;
    private GeolocationPermissions.Callback locationCallback;
    private String locationOrigin;
    private boolean permissionPending;

    @Override protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        surface = new FrameLayout(this);
        surface.setBackgroundColor(NIGHT);
        setContentView(surface);
        if (Build.VERSION.SDK_INT >= 30) applyInsets();
        if (Build.VERSION.SDK_INT >= 33) getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
            android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::goBack
        );
        startWeather();
    }

    @SuppressWarnings("deprecation")
    private void applyInsets() {
        getWindow().setDecorFitsSystemWindows(false);
        final int insetTypes = WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout()
            | WindowInsets.Type.ime();
        surface.setOnApplyWindowInsetsListener((view, insets) -> {
            Insets safe = insets.getInsets(insetTypes);
            view.setPadding(safe.left, safe.top, safe.right, safe.bottom);
            // The child already has the reduced viewport. Do not add a second
            // keyboard or cutout offset in newer versions of System WebView.
            return new WindowInsets.Builder(insets).setInsets(insetTypes, Insets.NONE)
                .setDisplayCutout(null).build();
        });
        surface.requestApplyInsets();
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void startWeather() {
        if (isFinishing() || isDestroyed()) return;
        removeBrowser();
        surface.removeAllViews();
        final String policy;
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                getAssets().open("script.sha256"), StandardCharsets.US_ASCII))) {
            policy = WeatherPolicy.contentPolicy(reader.readLine());
        } catch (IOException | IllegalArgumentException e) {
            message("未能读取天气应用", "安装文件不完整，请重新安装。");
            return;
        }
        try {
            browser = new WebView(this);
        } catch (RuntimeException | LinkageError missingWebView) {
            showSystemUpdate();
            return;
        }
        WebSettings settings = browser.getSettings();
        if (!WeatherPolicy.supportsLayout(settings.getUserAgentString())) {
            showSystemUpdate();
            return;
        }
        settings.setAllowContentAccess(false);
        settings.setAllowFileAccess(false);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setSupportMultipleWindows(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setSafeBrowsingEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setGeolocationEnabled(true);
        settings.setJavaScriptEnabled(true);
        settings.setTextZoom(100);
        settings.setUserAgentString(settings.getUserAgentString() + " " + WeatherPolicy.CLIENT);
        CookieManager.getInstance().setAcceptThirdPartyCookies(browser, false);
        WebView.setWebContentsDebuggingEnabled(false);
        browser.setBackgroundColor(NIGHT);
        browser.setSaveEnabled(false);
        browser.setWebViewClient(new WeatherClient(policy));
        browser.setWebChromeClient(new LocationClient());
        surface.addView(browser, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
        browser.loadUrl(WeatherPolicy.HOME);
    }

    private final class WeatherClient extends WebViewClient {
        private final String policy;
        WeatherClient(String policy) { this.policy = policy; }

        @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            String url = request.getUrl().toString();
            if (!"GET".equals(request.getMethod())) return denied();
            if (!request.isForMainFrame()) {
                if (request.isRedirect()) return denied();
                if (WeatherPolicy.CMA_INDEX.equals(url)) return alertIndex(request);
                return WeatherPolicy.subresource(url) ? null : denied();
            }
            if (!WeatherPolicy.localPage(url)) return denied();
            try {
                InputStream document = getAssets().open("index.html");
                Map<String, String> headers = new HashMap<>();
                headers.put("Content-Security-Policy", policy);
                headers.put("Referrer-Policy", "strict-origin");
                headers.put("Permissions-Policy", "geolocation=(self), microphone=(), camera=()");
                headers.put("X-Content-Type-Options", "nosniff");
                headers.put("Cache-Control", "no-store");
                return new WebResourceResponse("text/html", "UTF-8", 200, "OK", headers, document);
            } catch (IOException error) {
                loadFailed(view);
                return denied();
            }
        }

        // WebView calls this interceptor off the UI thread. The alerts page
        // requests the fixed feed only when the user opens its detail view.
        private WebResourceResponse alertIndex(WebResourceRequest request) {
            for (Map.Entry<String, String> header : request.getRequestHeaders().entrySet()) {
                if ("Origin".equalsIgnoreCase(header.getKey()) && !WeatherPolicy.localOrigin(header.getValue())) {
                    return denied();
                }
            }
            Map<String, String> headers = new HashMap<>();
            headers.put("Access-Control-Allow-Origin", WeatherPolicy.ORIGIN);
            headers.put("X-Content-Type-Options", "nosniff");
            headers.put("Cache-Control", "no-store");
            try {
                byte[] data = AlertIndex.read();
                headers.put("Content-Length", Integer.toString(data.length));
                return new WebResourceResponse("application/rss+xml", "UTF-8", 200, "OK", headers,
                    new ByteArrayInputStream(data));
            } catch (IOException | SecurityException unavailable) {
                return new WebResourceResponse("text/plain", "UTF-8", 503, "Service Unavailable", headers,
                    new ByteArrayInputStream(new byte[0]));
            }
        }

        private WebResourceResponse denied() {
            return new WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden", new HashMap<>(),
                new ByteArrayInputStream(new byte[0]));
        }

        @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            if (!request.isForMainFrame()) return true;
            Uri uri = request.getUrl();
            if (WeatherPolicy.localPage(uri.toString())) return false;
            if (request.hasGesture() && !request.isRedirect() && "GET".equals(request.getMethod())
                    && WeatherPolicy.externalCredit(uri.toString())) {
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, uri).addCategory(Intent.CATEGORY_BROWSABLE));
                } catch (ActivityNotFoundException | SecurityException unavailable) {
                    Toast.makeText(MainActivity.this, "无法打开浏览器，请检查系统设置", Toast.LENGTH_SHORT).show();
                }
            }
            return true;
        }

        @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            if (request.isForMainFrame()) loadFailed(view);
        }

        @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            loadFailed(view);
            return true;
        }
    }

    private void loadFailed(WebView source) {
        runOnUiThread(() -> {
            if (browser == source && !isFinishing() && !isDestroyed()) {
                message("未能打开天气", "请重新加载页面。收藏的城市仍保存在本机。");
            }
        });
    }

    private final class LocationClient extends WebChromeClient {
        @Override public void onGeolocationPermissionsShowPrompt(
                String origin, GeolocationPermissions.Callback callback) {
            if (!WeatherPolicy.localOrigin(origin) || browser == null || isFinishing() || permissionPending) {
                callback.invoke(origin, false, false);
                return;
            }
            if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                callback.invoke(origin, true, false);
                return;
            }
            locationCallback = callback;
            locationOrigin = origin;
            permissionPending = true;
            requestPermissions(new String[] { Manifest.permission.ACCESS_COARSE_LOCATION }, LOCATION_REQUEST);
        }

        @Override public void onGeolocationPermissionsHidePrompt() {
            locationCallback = null;
            locationOrigin = null;
        }
    }

    private void finishLocation(boolean granted) {
        GeolocationPermissions.Callback callback = locationCallback;
        String origin = locationOrigin;
        locationOrigin = null;
        locationCallback = null;
        if (callback != null) callback.invoke(origin, granted, false);
    }

    @Override public void onRequestPermissionsResult(int request, String[] permissions, int[] grants) {
        super.onRequestPermissionsResult(request, permissions, grants);
        if (request != LOCATION_REQUEST) return;
        permissionPending = false;
        finishLocation(permissions.length == 1 && grants.length == 1
            && Manifest.permission.ACCESS_COARSE_LOCATION.equals(permissions[0])
            && grants[0] == PackageManager.PERMISSION_GRANTED);
    }

    private void showSystemUpdate() {
        message("需要更新系统网页组件", "请在系统更新或应用商店中更新 Android System WebView 或 Chrome 至 108 或更高版本，然后重新打开天气。");
    }

    private void message(String title, String explanation) {
        removeBrowser();
        surface.removeAllViews();
        LinearLayout panel = new LinearLayout(this);
        panel.setGravity(Gravity.CENTER);
        panel.setOrientation(LinearLayout.VERTICAL);
        int pad = Math.round(26 * getResources().getDisplayMetrics().density);
        panel.setPadding(pad, pad, pad, pad);
        TextView heading = new TextView(this);
        heading.setText(title);
        heading.setTextSize(23);
        heading.setGravity(Gravity.CENTER);
        heading.setTextColor(Color.WHITE);
        panel.addView(heading);
        TextView detail = new TextView(this);
        detail.setText(explanation);
        detail.setTextColor(0xffd1e4fb);
        detail.setTextSize(16);
        detail.setGravity(Gravity.CENTER);
        detail.setPadding(0, pad, 0, pad);
        panel.addView(detail);
        Button retry = new Button(this);
        retry.setText("重新打开");
        retry.setOnClickListener(v -> startWeather());
        panel.addView(retry);
        surface.addView(panel, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    private void goBack() {
        if (browser != null && browser.canGoBack()) browser.goBack();
        else if (!moveTaskToBack(true)) finish();
    }

    @SuppressWarnings("deprecation")
    @Override public void onBackPressed() { goBack(); }

    @Override protected void onResume() {
        super.onResume();
        if (browser != null) {
            browser.resumeTimers();
            browser.onResume();
        }
    }

    @Override protected void onPause() {
        if (browser != null) {
            browser.onPause();
            browser.pauseTimers();
        }
        super.onPause();
    }

    private void removeBrowser() {
        finishLocation(false);
        if (browser == null) return;
        WebView previous = browser;
        browser = null;
        surface.removeView(previous);
        previous.destroy();
    }

    @Override protected void onDestroy() {
        removeBrowser();
        super.onDestroy();
    }
}
