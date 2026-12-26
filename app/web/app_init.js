// Force unregister stale service workers on load.
if ('serviceWorker' in navigator) {
  navigator.serviceWorker.getRegistrations().then(function (registrations) {
    for (var registration of registrations) {
      registration.unregister();
      console.log('Unregistered stale service worker:', registration);
    }
  });
}

// Vercel Speed Insights queue stub.
window.si = window.si || function () {
  (window.siq = window.siq || []).push(arguments);
};
