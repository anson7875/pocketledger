(function () {
  const THRESHOLD = 60;
  const MAX_PULL = 88;
  let startY = null;
  let currentPull = 0;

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
    indicator.classList.remove("border-emerald-400", "text-emerald-600");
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
        indicator.classList.add("border-emerald-400", "text-emerald-600");
      } else {
        indicator.classList.remove("border-emerald-400", "text-emerald-600");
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
        window.location.reload();
        return;
      }
      resetIndicator(indicator, icon);
    },
    { passive: true }
  );
})();
