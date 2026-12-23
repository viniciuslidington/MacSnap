// Content and downloads work without JavaScript. Demos and reveals are progressive enhancements.
document.documentElement.classList.add("has-js");

const copy = JSON.parse(document.querySelector("#site-copy").textContent);
const formatCopy = (message, values) =>
  message.replace(/\{(\w+)\}/g, (token, key) => values[key] ?? token);

// Each language is a real static page; keep the current section when switching.
for (const link of document.querySelectorAll("[data-language-link]")) {
  link.addEventListener("click", () => {
    link.hash = window.location.hash;
  });
}

// Open target <details> (such as #privacidade) when navigating by hash.
function openHashDetails() {
  const id = window.location.hash.slice(1);
  if (!id) return;
  const target = document.getElementById(id);
  if (target && target.tagName === "DETAILS") target.open = true;
}
window.addEventListener("hashchange", openHashDetails);
openHashDetails();

// Mobile full-height menu toggle with staggered link entrance.
const menuToggle = document.querySelector("[data-menu-toggle]");
const mobileMenu = document.querySelector("[data-mobile-menu]");
if (menuToggle && mobileMenu) {
  let menuOpen = false;
  let closeTimer = 0;
  const pageContent = document.querySelectorAll("main, .site-footer");
  mobileMenu.inert = true;

  const setMenuOpen = (open, { restoreFocus = false } = {}) => {
    if (menuOpen === open) return;
    menuOpen = open;
    clearTimeout(closeTimer);
    menuToggle.setAttribute("aria-expanded", String(open));
    menuToggle.setAttribute(
      "aria-label",
      open ? menuToggle.dataset.closeLabel : menuToggle.dataset.openLabel,
    );
    document.body.classList.toggle("menu-open", open);
    if (!open && (restoreFocus || mobileMenu.contains(document.activeElement))) {
      menuToggle.focus({ preventScroll: true });
    }
    mobileMenu.inert = !open;
    pageContent.forEach((element) => { element.inert = open; });
    mobileMenu.setAttribute("aria-hidden", String(!open));

    if (open) {
      mobileMenu.hidden = false;
      requestAnimationFrame(() => {
        if (menuOpen) mobileMenu.classList.add("is-open");
      });
    } else {
      mobileMenu.classList.remove("is-open");
      closeTimer = setTimeout(() => {
        if (!menuOpen) mobileMenu.hidden = true;
      }, 500);
    }
  };

  menuToggle.addEventListener("click", () => setMenuOpen(!menuOpen));

  for (const link of document.querySelectorAll("[data-mobile-link], .site-header a[href^=\"#\"]")) {
    link.addEventListener("click", () => {
      if (!menuOpen) return;
      setMenuOpen(false);
      if (link.hash) {
        const target = document.getElementById(link.hash.slice(1));
        if (target) {
          target.setAttribute("tabindex", "-1");
          target.focus({ preventScroll: true });
        }
      }
    });
  }

  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && menuOpen) {
      event.preventDefault();
      setMenuOpen(false, { restoreFocus: true });
    }
  });

  const desktopQuery = window.matchMedia("(min-width: 961px)");
  desktopQuery.addEventListener("change", (event) => {
    if (event.matches && menuOpen) setMenuOpen(false);
  });
}

// Active section indicator in primary navigation.
const navLinks = [...document.querySelectorAll('.primary-nav a[href^="#"]')];
if (navLinks.length && typeof IntersectionObserver === "function") {
  const linkById = new Map();
  const sections = [];
  for (const link of navLinks) {
    const id = link.getAttribute("href").slice(1);
    const section = document.getElementById(id);
    if (section) {
      linkById.set(id, link);
      sections.push(section);
    }
  }
  const setActiveNav = (activeId) => {
    for (const [id, link] of linkById) {
      if (id === activeId) link.setAttribute("aria-current", "location");
      else link.removeAttribute("aria-current");
    }
  };
  const visibleSections = new Set();
  const navObserver = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (entry.isIntersecting) visibleSections.add(entry.target.id);
        else visibleSections.delete(entry.target.id);
      }
      setActiveNav(sections.find((section) => visibleSections.has(section.id))?.id);
    },
    { rootMargin: "-25% 0px -60% 0px", threshold: 0 },
  );
  sections.forEach((section) => navObserver.observe(section));
}

// Copy terminal install command with inline polite confirmation.
const copyButton = document.querySelector("[data-copy-command]");
const command = document.querySelector("#install-command");
const copyStatus = document.querySelector(".copy-status");

if (
  copyButton &&
  command &&
  copyStatus &&
  navigator.clipboard &&
  window.isSecureContext
) {
  copyButton.hidden = false;
  copyButton.addEventListener("click", async () => {
    copyButton.disabled = true;
    try {
      await navigator.clipboard.writeText(
        command.textContent.replace(/\s+/g, " ").trim(),
      );
      copyStatus.textContent = copy.copySuccess;
      copyButton.textContent = copy.copied;
    } catch {
      copyStatus.textContent = copy.copyFailure;
    } finally {
      copyButton.disabled = false;
    }
  });
}

// Keep motion local to the artwork, and stop listening when visitors opt out.
const motionPreference = window.matchMedia(
  "(hover: hover) and (pointer: fine) and (prefers-reduced-motion: no-preference)",
);
const motionSurfaces = document.querySelectorAll(".hero-product");
let stopMotion = () => {};

function configureMotion() {
  stopMotion();
  if (!motionPreference.matches) return;

  const controller = new AbortController();
  const cleanups = [];
  for (const surface of motionSurfaces) {
    let frame = 0;
    let pointerX = 0;
    let pointerY = 0;
    const reset = () => {
      cancelAnimationFrame(frame);
      frame = 0;
      surface.classList.remove("is-tracking");
      surface.style.removeProperty("--pointer-x");
      surface.style.removeProperty("--pointer-y");
    };
    surface.addEventListener(
      "pointermove",
      (event) => {
        if (event.pointerType !== "mouse" || event.buttons) return;
        if (frame) return;
        const bounds = surface.getBoundingClientRect();
        pointerX = (event.clientX - bounds.left) / bounds.width - 0.5;
        pointerY = (event.clientY - bounds.top) / bounds.height - 0.5;
        frame = requestAnimationFrame(() => {
          surface.classList.add("is-tracking");
          surface.style.setProperty("--pointer-x", `${pointerX * 16}px`);
          surface.style.setProperty("--pointer-y", `${pointerY * 12}px`);
          frame = 0;
        });
      },
      { signal: controller.signal },
    );
    surface.addEventListener("pointerleave", reset, {
      signal: controller.signal,
    });
    surface.addEventListener("pointercancel", reset, {
      signal: controller.signal,
    });
    window.addEventListener("scroll", reset, {
      signal: controller.signal,
      passive: true,
    });
    window.addEventListener("blur", reset, { signal: controller.signal });
    document.addEventListener(
      "visibilitychange",
      () => {
        if (document.hidden) reset();
      },
      { signal: controller.signal },
    );
    cleanups.push(reset);
  }
  stopMotion = () => {
    controller.abort();
    cleanups.forEach((reset) => reset());
  };
}
motionPreference.addEventListener("change", configureMotion);
configureMotion();

// Brief previews run once in view. User input always takes over immediately.
const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
function onceInView(element, play) {
  let done = false;
  let running = false;
  let focused = true;
  let ratio = 0;
  let visible = false;
  let frame = 0;
  let stop = () => {};
  let disconnect = () => {};
  const pause = () => {
    if (!running) return;
    running = false;
    const cleanup = stop;
    stop = () => {};
    cleanup();
  };
  const cleanup = () => {
    cancelAnimationFrame(frame);
    disconnect();
    document.removeEventListener("visibilitychange", contextChanged);
    reducedMotion.removeEventListener("change", contextChanged);
    window.removeEventListener("blur", blur);
    window.removeEventListener("focus", focus);
  };
  const finish = () => {
    done = true;
    running = false;
    stop = () => {};
    cleanup();
  };
  const maybePlay = () => {
    if (done || running || !visible || ratio < 0.45 ||
        reducedMotion.matches || document.hidden || !focused) return;
    running = true;
    const stopPlayback = play(finish) || (() => {});
    if (!done) stop = stopPlayback;
  };
  const checkVisibility = (nextRatio, nextVisible) => {
    ratio = nextRatio;
    visible = nextVisible;
    if (!visible) pause();
    maybePlay();
  };
  const checkRect = () => {
    frame = 0;
    const rect = element.getBoundingClientRect();
    const height = Math.max(
      0,
      Math.min(rect.bottom, innerHeight) - Math.max(rect.top, 0),
    );
    checkVisibility(rect.height ? height / rect.height : 0, height > 0);
  };
  const queue = () => {
    if (!done && !frame) frame = requestAnimationFrame(checkRect);
  };
  const contextChanged = () => {
    if (document.hidden || reducedMotion.matches) pause();
    else queue();
  };
  const blur = () => {
    focused = false;
    pause();
  };
  const focus = () => {
    focused = true;
    queue();
  };
  document.addEventListener("visibilitychange", contextChanged);
  reducedMotion.addEventListener("change", contextChanged);
  window.addEventListener("blur", blur);
  window.addEventListener("focus", focus);
  if (typeof IntersectionObserver === "function") {
    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries)
          checkVisibility(entry.intersectionRatio, entry.isIntersecting);
      },
      { threshold: [0, 0.45] },
    );
    disconnect = () => observer.disconnect();
    observer.observe(element);
  } else {
    // Embedded browsers may omit IntersectionObserver. Read once per scroll frame.
    window.addEventListener("scroll", queue, { passive: true });
    window.addEventListener("resize", queue);
    disconnect = () => {
      window.removeEventListener("scroll", queue);
      window.removeEventListener("resize", queue);
    };
    queue();
  }
  return () => {
    // User takeover is permanent; an interrupted automatic preview is retryable.
    done = true;
    pause();
    cleanup();
  };
}

const layoutDemo = document.querySelector("[data-layout-demo]");
const layoutResult = document.querySelector("[data-layout-result]");
const layoutCaption = document.querySelector("[data-layout-caption]");
function previewLayout(slot, describe = false) {
  if (!slot || !layoutResult) return;
  const [x, y, width, height] = slot.dataset.layoutFrame.split(" ");
  layoutResult.style.setProperty("--preview-x", `${x}%`);
  layoutResult.style.setProperty("--preview-y", `${y}%`);
  layoutResult.style.setProperty("--preview-width", `${width}%`);
  layoutResult.style.setProperty("--preview-height", `${height}%`);
  if (describe) {
    layoutCaption.textContent = formatCopy(copy.layoutSelected, {
      label: slot.getAttribute("aria-label"),
    });
  }
}

if (layoutDemo) {
  const trigger = layoutDemo.querySelector(".layout-trigger");
  const panel = layoutDemo.querySelector(".layout-panel");
  const slots = [...layoutDemo.querySelectorAll(".layout-template button")];
  slots.forEach((slot) => { slot.disabled = false; });
  const initialCaption = layoutCaption.textContent.trim();
  const selectedSlot = () => slots.find((slot) => slot.getAttribute("aria-pressed") === "true");
  const restorePreview = () => {
    const selection = selectedSlot();
    previewLayout(selection ?? slots[0], !!selection);
    if (!selection) layoutCaption.textContent = initialCaption;
  };
  let userControlled = false;
  let isOpen = null;
  let cancelIntro = () => {};
  const setOpen = (open) => {
    if (isOpen === open) return;
    isOpen = open;
    if (!open && panel.contains(document.activeElement))
      trigger.focus({ preventScroll: true });
    layoutDemo.classList.toggle("is-open", open);
    trigger.setAttribute("aria-expanded", String(open));
    trigger.setAttribute(
      "aria-label",
      open ? copy.hideLayouts : copy.showLayouts,
    );
    panel.inert = !open;
    panel.setAttribute("aria-hidden", String(!open));
  };
  const takeOver = () => {
    if (userControlled) return;
    userControlled = true;
    cancelIntro();
  };
  layoutDemo.classList.add("is-enhanced");
  trigger.hidden = false;
  setOpen(true);
  cancelIntro = onceInView(layoutDemo, (finish) => {
    const timers = [];
    const highlight = (index) => {
      slots.forEach((slot, i) =>
        slot.classList.toggle("is-demo-active", i === index),
      );
      previewLayout(slots[index] ?? selectedSlot() ?? slots[0]);
    };
    [0, 3, 10].forEach((index, step) => {
      timers.push(setTimeout(() => highlight(index), 950 + step * 600));
    });
    timers.push(
      setTimeout(() => {
        highlight(-1);
        finish();
      }, 3200),
    );
    return () => {
      timers.forEach(clearTimeout);
      highlight(-1);
    };
  });
  layoutDemo.addEventListener("pointerenter", (event) => {
    if (event.pointerType === "mouse") takeOver();
  });
  layoutDemo.addEventListener("pointerleave", restorePreview);
  layoutDemo.addEventListener("focus", takeOver, true);
  layoutDemo.addEventListener("focusout", (event) => {
    if (!layoutDemo.contains(event.relatedTarget)) restorePreview();
  });
  layoutDemo.addEventListener("pointerdown", takeOver);
  trigger.addEventListener("click", () => {
    const open = trigger.getAttribute("aria-expanded") === "true";
    takeOver();
    setOpen(!open);
  });
  layoutDemo.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;
    event.preventDefault();
    takeOver();
    setOpen(false);
    trigger.focus({ preventScroll: true });
  });
}

const layoutButtons = document.querySelectorAll(".layout-playground button");
for (const button of layoutButtons) {
  button.addEventListener("pointerenter", () => previewLayout(button, true));
  button.addEventListener("focus", () => previewLayout(button, true));
  button.addEventListener("click", () => {
    for (const other of layoutButtons)
      other.setAttribute("aria-pressed", "false");
    button.setAttribute("aria-pressed", "true");
    previewLayout(button, true);
  });
}

// Drag the actual seam; the same handle exposes slider keys and values to AT.
const pairDemo = document.querySelector("[data-pair-demo]");
if (pairDemo) {
  const handle = pairDemo.querySelector("[data-pair-handle]");
  const diagram = pairDemo.querySelector(".pair-diagram");
  const ratio = pairDemo.querySelector("[data-pair-ratio]");
  const min = Number(handle.getAttribute("aria-valuemin"));
  const max = Number(handle.getAttribute("aria-valuemax"));
  let value = Number(handle.getAttribute("aria-valuenow"));
  let drag = null;
  let cancelPairPreview = () => {};
  handle.addEventListener("focus", () => cancelPairPreview());
  const updatePair = (nextValue) => {
    const first = Math.max(min, Math.min(max, Math.round(nextValue)));
    if (first === value && diagram.style.gridTemplateColumns) return;
    const second = 100 - first;
    value = first;
    diagram.style.gridTemplateColumns = `minmax(0, ${first}fr) 12px minmax(0, ${second}fr)`;
    handle.setAttribute("aria-valuenow", String(first));
    handle.setAttribute(
      "aria-valuetext",
      formatCopy(copy.splitValue, { first, second }),
    );
    ratio.textContent = `${first}% ↔ ${second}%`;
  };
  const stopDrag = () => {
    if (!drag) return;
    const pointerId = drag.pointerId;
    drag = null;
    pairDemo.classList.remove("is-dragging");
    if (handle.hasPointerCapture(pointerId))
      handle.releasePointerCapture(pointerId);
  };
  const moveDivider = (event) => {
    if (!drag || event.pointerId !== drag.pointerId) return;
    updatePair(drag.value + ((event.clientX - drag.x) / drag.width) * 100);
  };
  handle.addEventListener("pointerdown", (event) => {
    if (!event.isPrimary || event.button !== 0 || drag) return;
    cancelPairPreview();
    const style = getComputedStyle(diagram);
    const width =
      diagram.clientWidth -
      parseFloat(style.paddingLeft) -
      parseFloat(style.paddingRight) -
      diagram.querySelector(".pair-divider").offsetWidth;
    if (width <= 0) return;
    event.preventDefault();
    handle.focus({ preventScroll: true });
    drag = { pointerId: event.pointerId, x: event.clientX, value, width };
    handle.setPointerCapture(event.pointerId);
    pairDemo.classList.add("is-dragging");
  });
  handle.addEventListener("pointermove", moveDivider);
  handle.addEventListener("pointerup", (event) => {
    if (!drag || event.pointerId !== drag.pointerId) return;
    moveDivider(event);
    stopDrag();
  });
  handle.addEventListener("pointercancel", stopDrag);
  handle.addEventListener("lostpointercapture", stopDrag);
  window.addEventListener("blur", stopDrag);
  window.addEventListener("resize", stopDrag);
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) stopDrag();
  });
  handle.addEventListener("keydown", (event) => {
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    const values = {
      ArrowLeft: value - 1,
      ArrowDown: value - 1,
      ArrowRight: value + 1,
      ArrowUp: value + 1,
      PageDown: value - 10,
      PageUp: value + 10,
      Home: min,
      End: max,
    };
    if (!Object.hasOwn(values, event.key)) return;
    event.preventDefault();
    cancelPairPreview();
    stopDrag();
    updatePair(values[event.key]);
  });
  updatePair(value);
  pairDemo.querySelector("[data-static-divider]").hidden = true;
  pairDemo.querySelector(".pair-hint").hidden = false;
  handle.hidden = false;
  cancelPairPreview = onceInView(diagram, (finish) => {
    const initial = value;
    const keyframes = [initial, 49, 61, initial];
    let start;
    let frame;
    pairDemo.classList.add("is-previewing");
    const tick = (now) => {
      start ??= now;
      const progress = Math.min(1, (now - start) / 2400);
      const segment = Math.min(2, Math.floor(progress * 3));
      const phase = progress * 3 - segment;
      const eased = phase * phase * (3 - 2 * phase);
      updatePair(
        keyframes[segment] +
          (keyframes[segment + 1] - keyframes[segment]) * eased,
      );
      if (progress < 1) frame = requestAnimationFrame(tick);
      else {
        pairDemo.classList.remove("is-previewing");
        finish();
      }
    };
    frame = requestAnimationFrame(tick);
    return () => {
      cancelAnimationFrame(frame);
      pairDemo.classList.remove("is-previewing");
    };
  });
}

const monitors = document.querySelector(".screen-drawing");
if (monitors) {
  onceInView(monitors, (finish) => {
    monitors.classList.add("is-demonstrating");
    const timer = setTimeout(() => {
      monitors.classList.remove("is-demonstrating");
      finish();
    }, 2000);
    return () => {
      clearTimeout(timer);
      monitors.classList.remove("is-demonstrating");
    };
  });
}

// B7 Scroll reveal sections: rise 32px and fade in once via IntersectionObserver.
const revealSections = [...document.querySelectorAll(".reveal-section")];
if (revealSections.length) {
  if (reducedMotion.matches || typeof IntersectionObserver !== "function") {
    revealSections.forEach((section) => section.classList.add("is-visible"));
  } else {
    const revealObserver = new IntersectionObserver(
      (entries, observer) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          entry.target.classList.add("is-visible");
          observer.unobserve(entry.target);
        }
      },
      { threshold: 0.1, rootMargin: "0px 0px -32px 0px" },
    );
    revealSections.forEach((section) => revealObserver.observe(section));
  }
}

// B11 Mandatory Tagline Reveal: words activate individually in reading order on scroll.
const taglineEl = document.querySelector("[data-tagline-reveal]");
if (taglineEl) {
  const fullText = taglineEl.textContent.trim();
  const tokens = fullText.split(/\s+/);
  taglineEl.textContent = "";
  const wordSpans = tokens.map((word, index) => {
    const span = document.createElement("span");
    span.className = "reveal-word";
    span.textContent = word;
    taglineEl.appendChild(span);
    if (index < tokens.length - 1) {
      taglineEl.appendChild(document.createTextNode(" "));
    }
    return span;
  });

  const revealAllWords = () => {
    wordSpans.forEach((span) => span.classList.add("is-active"));
  };

  let taglineFrame = 0;
  let listening = false;

  const updateTaglineWords = () => {
    taglineFrame = 0;
    if (reducedMotion.matches) {
      revealAllWords();
      return;
    }
    const rect = taglineEl.getBoundingClientRect();
    const startY = window.innerHeight * 0.84;
    const endY = window.innerHeight * 0.36;
    const progress = Math.max(
      0,
      Math.min(1, (startY - rect.top) / Math.max(1, startY - endY)),
    );
    const activeCount = Math.floor(progress * wordSpans.length);
    wordSpans.forEach((span, index) => {
      span.classList.toggle("is-active", index < activeCount);
    });
  };

  const scheduleTaglineUpdate = () => {
    if (!taglineFrame) taglineFrame = requestAnimationFrame(updateTaglineWords);
  };

  const attachScroll = () => {
    if (listening || reducedMotion.matches) return;
    listening = true;
    window.addEventListener("scroll", scheduleTaglineUpdate, { passive: true });
    window.addEventListener("resize", scheduleTaglineUpdate, { passive: true });
    scheduleTaglineUpdate();
  };

  const detachScroll = () => {
    if (!listening) return;
    listening = false;
    cancelAnimationFrame(taglineFrame);
    taglineFrame = 0;
    window.removeEventListener("scroll", scheduleTaglineUpdate);
    window.removeEventListener("resize", scheduleTaglineUpdate);
  };

  if (reducedMotion.matches) {
    revealAllWords();
  } else if (typeof IntersectionObserver === "function") {
    const taglineObserver = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting) attachScroll();
          else {
            updateTaglineWords();
            detachScroll();
          }
        }
      },
      { rootMargin: "120px 0px 120px 0px", threshold: 0 },
    );
    taglineObserver.observe(taglineEl);
  } else {
    revealAllWords();
  }

  reducedMotion.addEventListener("change", () => {
    if (reducedMotion.matches) {
      detachScroll();
      revealAllWords();
    } else {
      scheduleTaglineUpdate();
    }
  });
}
