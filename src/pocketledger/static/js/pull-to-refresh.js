(function () {
  const THRESHOLD = 60;
  const MAX_PULL = 88;
  const FX_AUTO_REFRESH_KEY = "fx-auto-reloaded-at";
  const FX_TIMEOUT_MS = 2500;
  let startY = null;
  let currentPull = 0;

  async function triggerFxAutoRefresh(force) {
    const controller = typeof AbortController !== "undefined" ? new AbortController() : null;
    const timer = controller ? setTimeout(function () { controller.abort(); }, FX_TIMEOUT_MS) : null;
    try {
      const url = "/api/v1/fx-rates/auto-refresh?force=" + (force ? "true" : "false");
      const resp = await fetch(url, {
        method: "POST",
        headers: { Accept: "application/json" },
        signal: controller ? controller.signal : undefined,
      });
      if (!resp.ok) return null;
      return await resp.json();
    } catch (_err) {
      return null;
    } finally {
      if (timer) clearTimeout(timer);
    }
  }

  window.refreshPageWithFx = async function (buttonEl) {
    if (buttonEl) {
      buttonEl.disabled = true;
      const svg = buttonEl.querySelector("svg");
      if (svg) svg.classList.add("animate-spin");
    }
    try {
      sessionStorage.setItem(FX_AUTO_REFRESH_KEY, String(Date.now()));
    } catch (_err) {}
    await triggerFxAutoRefresh(true);
    window.location.reload();
  };

  document.addEventListener("DOMContentLoaded", function () {
    if (window.location.pathname === "/fx-calculator") return;
    let isReload = false;
    try {
      const entries = performance.getEntriesByType && performance.getEntriesByType("navigation");
      isReload = Boolean(entries && entries.length > 0 && entries[0].type === "reload");
    } catch (_err) {
      isReload = false;
    }
    if (!isReload) return;

    try {
      const last = Number(sessionStorage.getItem(FX_AUTO_REFRESH_KEY) || "0");
      if (last && Date.now() - last < 10000) return;
      sessionStorage.setItem(FX_AUTO_REFRESH_KEY, String(Date.now()));
    } catch (_err) {}

    triggerFxAutoRefresh(true).then(function (data) {
      if (data && data.refreshed && data.changed) {
        window.location.reload();
      }
    });
  });

  function getElements() {
    return {
      indicator: document.getElementById("ptr-indicator"),
      icon: document.getElementById("ptr-icon"),
      modalRoot: document.getElementById("modal-root"),
    };
  }

  function resetIndicator(indicator, icon) {
    if (!indicator || !icon) return;
    indicator.style.transform = "translate(-50%, -24px)";
    indicator.style.opacity = "0";
    indicator.classList.remove(
      "border-emerald-400",
      "text-emerald-600",
      "dark:border-emerald-500/50",
      "dark:text-emerald-400"
    );
    icon.style.transform = "rotate(0deg)";
    icon.classList.remove("animate-spin");
  }

  document.addEventListener(
    "touchstart",
    function (event) {
      if (event.touches.length !== 1) return;
      const { modalRoot } = getElements();
      if (modalRoot && modalRoot.children.length > 0) return;
      if (window.scrollY > 0) return;
      startY = event.touches[0].clientY;
      currentPull = 0;
    },
    { passive: true }
  );

  document.addEventListener(
    "touchmove",
    function (event) {
      if (startY === null || event.touches.length !== 1) return;
      const rawDelta = event.touches[0].clientY - startY;
      if (rawDelta <= 0) {
        currentPull = 0;
        const { indicator, icon } = getElements();
        resetIndicator(indicator, icon);
        return;
      }

      currentPull = Math.min(rawDelta * 0.55, MAX_PULL);
      const { indicator, icon } = getElements();
      if (!indicator || !icon) return;

      const progress = Math.min(currentPull / THRESHOLD, 1);
      indicator.style.opacity = String(progress);
      indicator.style.transform = `translate(-50%, ${Math.round(currentPull - 20)}px)`;
      icon.style.transform = `rotate(${Math.round(currentPull * 4)}deg)`;

      if (currentPull >= THRESHOLD) {
        indicator.classList.add(
          "border-emerald-400",
          "text-emerald-600",
          "dark:border-emerald-500/50",
          "dark:text-emerald-400"
        );
      } else {
        indicator.classList.remove(
          "border-emerald-400",
          "text-emerald-600",
          "dark:border-emerald-500/50",
          "dark:text-emerald-400"
        );
      }
    },
    { passive: true }
  );

  document.addEventListener(
    "touchend",
    function () {
      if (startY === null) return;
      const { indicator, icon } = getElements();
      const shouldReload = currentPull >= THRESHOLD;
      startY = null;
      currentPull = 0;

      if (shouldReload && indicator && icon) {
        indicator.style.opacity = "1";
        indicator.style.transform = "translate(-50%, 16px)";
        icon.classList.add("animate-spin");
        window.refreshPageWithFx();
        return;
      }
      resetIndicator(indicator, icon);
    },
    { passive: true }
  );
})();
