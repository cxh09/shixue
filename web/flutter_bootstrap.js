{{flutter_js}}
{{flutter_build_config}}

// 自定义引导：中文字体随应用本地提供（fonts/NotoSansSC-*.woff2），
// 把引擎的字体回退地址也指向本地目录，避免运行时访问 fonts.gstatic.com 造成卡顿。
_flutter.loader.load({
  config: {
    fontFallbackBaseUrl: 'fonts/_fallback/',
  },
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}},
  },
});
