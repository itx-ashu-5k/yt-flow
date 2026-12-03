(function () {
  'use strict';

  const CONFIG = {
    landingUrl: 'https://itx-ashu-5k.github.io/yt-flow/',
    manifestUrl: 'https://raw.githubusercontent.com/itx-ashu-5k/yt-flow/main/version.json',
    releasesLatestUrl: 'https://github.com/itx-ashu-5k/yt-flow/releases/latest',
    upiId: 'ashishkhardah-1@oksbi',
    upiPayeeName: 'Ashish Sharma',
    telegramUrl: 'https://t.me/Developer_ashish_007',
    telegramHandle: '@Developer_ashish_007',
    email: 'ashishkhardah@gmail.com',
  };

  const PLANS = {
    monthly: { title: 'Monthly', price: 29, subtitle: '30 days • Full Pro unlock' },
    yearly: { title: 'Yearly', price: 199, subtitle: '365 days • Best value (Save 43%)' },
    lifetime: { title: 'Lifetime', price: 299, subtitle: 'One-time payment • Never expires' },
  };

  let activePlanKey = 'yearly';
  let activeInvitedRef = '';
  let activeBuyerDeviceId = '';

  function normalizeRefCode(raw) {
    const cleaned = String(raw || '')
      .trim()
      .toUpperCase()
      .replace(/[^A-Z0-9-]/g, '');
    if (!cleaned) return '';
    const withPrefix = cleaned.startsWith('YTF-')
      ? cleaned
      : 'YTF-' + cleaned.replace(/^-+/, '');
    if (withPrefix === 'YTF-' || withPrefix.length < 6) return '';
    return withPrefix.slice(0, 20);
  }

  function showToast(msg) {
    const el = document.getElementById('toast');
    if (!el) return;
    el.textContent = msg;
    el.hidden = false;
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => {
      el.hidden = true;
    }, 2600);
  }

  function copyText(text, label) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(
        () => showToast(`${label} copied!`),
        () => fallbackCopy(text, label)
      );
    } else {
      fallbackCopy(text, label);
    }
  }

  function fallbackCopy(text, label) {
    const ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    try {
      document.execCommand('copy');
      showToast(`${label} copied!`);
    } catch (_) {
      showToast(`Copy: ${text}`);
    }
    document.body.removeChild(ta);
  }

  // ---- Theme Switcher ----
  function initTheme() {
    const saved = localStorage.getItem('ytf_web_theme');
    const prefersDark =
      window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
    const theme = saved || (prefersDark ? 'dark' : 'light');
    applyTheme(theme);

    const toggleBtn = document.getElementById('theme-toggle');
    if (toggleBtn) {
      toggleBtn.addEventListener('click', () => {
        const cur = document.documentElement.getAttribute('data-theme') || 'light';
        const next = cur === 'dark' ? 'light' : 'dark';
        localStorage.setItem('ytf_web_theme', next);
        applyTheme(next);
      });
    }
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute('data-theme', theme);
    const toggleBtn = document.getElementById('theme-toggle');
    if (toggleBtn) {
      toggleBtn.textContent = theme === 'dark' ? '☀' : '☾';
      toggleBtn.setAttribute(
        'aria-label',
        theme === 'dark' ? 'Switch to Light Mode' : 'Switch to Dark Mode'
      );
    }
  }

  // ---- Live Latest Release Sync from version.json ----
  async function syncLatestManifest() {
    try {
      const resp = await fetch(`${CONFIG.manifestUrl}?cb=${Math.floor(Date.now() / 60000)}`);
      if (!resp.ok) return;
      const data = await resp.json();
      const ver = String(data.latestVersion || '').trim();
      const apks = data.apks || {};
      const armUrl = apks['arm64-v8a'] || apks.universal || CONFIG.releasesLatestUrl;
      const uniUrl = apks.universal || armUrl || CONFIG.releasesLatestUrl;

      if (ver) {
        const heroVer = document.getElementById('hero-version-text');
        if (heroVer) heroVer.textContent = `Latest v${ver} • Under 20 MB`;
        const primaryBtn = document.getElementById('download-apk-btn');
        if (primaryBtn) primaryBtn.href = armUrl;
        const headerBtn = document.getElementById('header-download-btn');
        if (headerBtn) headerBtn.href = armUrl;
        const uniBtn = document.getElementById('download-universal-btn');
        if (uniBtn) uniBtn.href = uniUrl;
        const refDownloadBtn = document.getElementById('unsynced-download-btn');
        if (refDownloadBtn) refDownloadBtn.href = armUrl;
      }
    } catch (_) {
      // Silent fallback to releases/latest URLs
    }
  }

  // ---- Invited Referral Detection (?ref=YTF-XXXX) ----
  function initIncomingReferral() {
    const params = new URLSearchParams(window.location.search);
    const paramRef = normalizeRefCode(params.get('ref'));
    if (paramRef) {
      activeInvitedRef = paramRef;
      sessionStorage.setItem('ytf_invited_ref', paramRef);
    } else {
      activeInvitedRef = normalizeRefCode(sessionStorage.getItem('ytf_invited_ref'));
    }

    const banner = document.getElementById('invite-banner');
    const bannerCode = document.getElementById('invite-banner-code');
    const checkoutRefInput = document.getElementById('checkout-ref-input');

    if (activeInvitedRef && banner && bannerCode) {
      bannerCode.textContent = activeInvitedRef;
      banner.hidden = false;
    }
    if (checkoutRefInput) {
      if (activeInvitedRef) checkoutRefInput.value = activeInvitedRef;
      checkoutRefInput.addEventListener('input', () => {
        activeInvitedRef = normalizeRefCode(checkoutRefInput.value);
        updateProCheckout();
      });
    }
  }

  // ---- Dynamic Pro Checkout + Live UPI QR SVG ----
  function buildUpiUri(plan) {
    const parts = [`YT Flow ${plan.title}`];
    if (activeBuyerDeviceId) parts.push(`[${activeBuyerDeviceId}]`);
    if (activeInvitedRef) parts.push(`[Ref:${activeInvitedRef}]`);
    const note = parts.join(' ');
    const qp = new URLSearchParams({
      pa: CONFIG.upiId,
      pn: CONFIG.upiPayeeName,
      cu: 'INR',
      am: String(plan.price),
      tn: note,
    });
    return `upi://pay?${qp.toString()}`;
  }

  function updateProCheckout() {
    const plan = PLANS[activePlanKey] || PLANS.yearly;
    const upiUri = buildUpiUri(plan);

    document.querySelectorAll('.plan-card').forEach((card) => {
      card.classList.toggle('active', card.dataset.plan === activePlanKey);
    });

    const payBtn = document.getElementById('upi-pay-btn');
    if (payBtn) {
      payBtn.href = upiUri;
      payBtn.textContent = `Pay ₹${plan.price} (${plan.title} Pro) via UPI`;
    }

    const qrWrap = document.getElementById('upi-qr-container');
    if (qrWrap && window.YtFlowQr) {
      qrWrap.innerHTML = window.YtFlowQr.renderSvg(upiUri, { size: 196, margin: 3 });
    }

    const qrCaption = document.getElementById('upi-qr-caption');
    if (qrCaption) {
      const captionBits = [`${CONFIG.upiId} • ₹${plan.price}`];
      if (activeBuyerDeviceId) captionBits.push(`Dev ${activeBuyerDeviceId}`);
      if (activeInvitedRef) captionBits.push(`Credits ${activeInvitedRef}`);
      if (captionBits.length === 1) captionBits[0] += ` (${plan.title})`;
      qrCaption.textContent = captionBits.join(' • ');
    }

    const tgBtn = document.getElementById('telegram-ss-btn');
    if (tgBtn) {
      const devText = activeBuyerDeviceId ? ` | Device ID: ${activeBuyerDeviceId}` : '';
      const refText = activeInvitedRef ? ` | Referred by: ${activeInvitedRef}` : '';
      const msg = `Hi Ashish, I paid ₹${plan.price} for YT Flow ${plan.title} Pro${devText}${refText}. Sending my payment screenshot for activation key.`;
      tgBtn.href = `${CONFIG.telegramUrl}?text=${encodeURIComponent(msg)}`;
    }
  }

  function initProCheckout() {
    const deviceInput = document.getElementById('checkout-device-input');
    const syncedDevice = normalizeRefCode(localStorage.getItem('ytf_synced_app_ref_code'));
    if (deviceInput) {
      if (syncedDevice && !deviceInput.value) {
        deviceInput.value = syncedDevice;
        activeBuyerDeviceId = syncedDevice;
      }
      deviceInput.addEventListener('input', () => {
        activeBuyerDeviceId = normalizeRefCode(deviceInput.value);
        updateProCheckout();
      });
    }

    document.querySelectorAll('.plan-card').forEach((card) => {
      card.addEventListener('click', () => {
        activePlanKey = card.dataset.plan || 'yearly';
        updateProCheckout();
      });
    });

    const copyUpiBtn = document.getElementById('copy-upi-btn');
    if (copyUpiBtn) {
      copyUpiBtn.addEventListener('click', () => copyText(CONFIG.upiId, 'UPI ID'));
    }

    updateProCheckout();
  }

  // ---- Device-Locked Referral Display (Synced Read-Only from YT Flow App) ----
  function extractIncomingAppSyncCode() {
    const rawHash = String(window.location.hash || '').replace(/^#/, '');
    if (rawHash) {
      const hashParams = new URLSearchParams(rawHash);
      const fromHash = normalizeRefCode(hashParams.get('sync'));
      if (fromHash) return fromHash;
    }
    const queryParams = new URLSearchParams(window.location.search);
    return normalizeRefCode(queryParams.get('sync'));
  }

  function initReferralBuilder() {
    const syncedPanel = document.getElementById('ref-synced-panel');
    const unsyncedPanel = document.getElementById('ref-unsynced-panel');
    const codeLabel = document.getElementById('synced-ref-code');
    const outputEl = document.getElementById('my-ref-link');
    const copyLinkBtn = document.getElementById('copy-ref-link-btn');
    const waBtn = document.getElementById('share-wa-btn');
    const tgShareBtn = document.getElementById('share-tg-btn');
    const claimBtn = document.getElementById('claim-reward-btn');

    // Purge legacy mutable browser-random codes so only device-locked app codes are ever used.
    localStorage.removeItem('ytf_my_ref_code');

    const incomingSync = extractIncomingAppSyncCode();
    if (incomingSync) {
      localStorage.setItem('ytf_synced_app_ref_code', incomingSync);
      const qp = new URLSearchParams(window.location.search);
      qp.delete('sync');
      const nextSearch = qp.toString() ? `?${qp.toString()}` : '';
      const cleanUrl = `${window.location.pathname}${nextSearch}`;
      if (window.history && window.history.replaceState) {
        window.history.replaceState(null, '', cleanUrl);
      }
    }

    const lockedCode = normalizeRefCode(
      incomingSync || localStorage.getItem('ytf_synced_app_ref_code')
    );

    if (!lockedCode) {
      if (syncedPanel) syncedPanel.hidden = true;
      if (unsyncedPanel) unsyncedPanel.hidden = false;
      return;
    }

    if (syncedPanel) syncedPanel.hidden = false;
    if (unsyncedPanel) unsyncedPanel.hidden = true;
    if (codeLabel) codeLabel.textContent = lockedCode;

    const deviceInput = document.getElementById('checkout-device-input');
    if (deviceInput && !deviceInput.value) {
      deviceInput.value = lockedCode;
      activeBuyerDeviceId = lockedCode;
      updateProCheckout();
    }

    const url = `${CONFIG.landingUrl}?ref=${encodeURIComponent(lockedCode)}`;
    if (outputEl) outputEl.textContent = url;

    const shareText =
      `Try YT Flow — 100% Ad-Free YouTube, Instagram Reels & Facebook Downloader APK (Under 20 MB)! ` +
      `(YouTube 4K, IG Reels/Photos/Carousels, FB Videos, Hindi Dubbed Audio & 320kbps MP3).\n` +
      `My Referral Code: ${lockedCode}\nDownload APK: ${url}`;

    if (waBtn) {
      waBtn.href = `https://wa.me/?text=${encodeURIComponent(shareText)}`;
    }
    if (tgShareBtn) {
      tgShareBtn.href = `https://t.me/share/url?url=${encodeURIComponent(url)}&text=${encodeURIComponent(shareText)}`;
    }
    if (claimBtn) {
      const claimMsg = `Hi Ashish, I referred 5 friends to YT Flow Pro using code ${lockedCode}. Please verify and send my Free Lifetime Pro key!`;
      claimBtn.href = `${CONFIG.telegramUrl}?text=${encodeURIComponent(claimMsg)}`;
    }

    if (copyLinkBtn) {
      copyLinkBtn.addEventListener('click', () => {
        copyText(url, 'Invite link');
      });
    }
  }

  // ---- FAQ Accordion ----
  function initFaq() {
    document.querySelectorAll('.faq-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        const item = btn.closest('.faq-item');
        if (!item) return;
        const expanded = item.classList.toggle('open');
        btn.setAttribute('aria-expanded', expanded ? 'true' : 'false');
        const mark = btn.querySelector('.faq-mark');
        if (mark) mark.textContent = expanded ? '−' : '+';
      });
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    initTheme();
    initIncomingReferral();
    initProCheckout();
    initReferralBuilder();
    initFaq();
    syncLatestManifest();
  });
})();
