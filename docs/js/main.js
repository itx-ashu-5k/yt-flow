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
        if (heroVer) heroVer.textContent = `Latest v${ver} • ~20 MB`;
        const primaryBtn = document.getElementById('download-apk-btn');
        if (primaryBtn) primaryBtn.href = armUrl;
        const headerBtn = document.getElementById('header-download-btn');
        if (headerBtn) headerBtn.href = armUrl;
        const uniBtn = document.getElementById('download-universal-btn');
        if (uniBtn) uniBtn.href = uniUrl;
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
    const note = activeInvitedRef
      ? `YT Flow ${plan.title} [Ref:${activeInvitedRef}]`
      : `YT Flow ${plan.title} Pro`;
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
      qrCaption.textContent = activeInvitedRef
        ? `${CONFIG.upiId} • ₹${plan.price} (Credits ${activeInvitedRef})`
        : `${CONFIG.upiId} • ₹${plan.price} (${plan.title})`;
    }

    const tgBtn = document.getElementById('telegram-ss-btn');
    if (tgBtn) {
      const refText = activeInvitedRef ? ` | Referred by: ${activeInvitedRef}` : '';
      const msg = `Hi Ashish, I paid ₹${plan.price} for YT Flow ${plan.title} Pro${refText}. Sending my payment screenshot for activation key.`;
      tgBtn.href = `${CONFIG.telegramUrl}?text=${encodeURIComponent(msg)}`;
    }
  }

  function initProCheckout() {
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

  // ---- Interactive Viral Referral Link Builder (5 Friends = Free Lifetime) ----
  function initReferralBuilder() {
    const input = document.getElementById('my-ref-input');
    const outputEl = document.getElementById('my-ref-link');
    const genBtn = document.getElementById('gen-ref-btn');
    const copyLinkBtn = document.getElementById('copy-ref-link-btn');
    const waBtn = document.getElementById('share-wa-btn');
    const tgShareBtn = document.getElementById('share-tg-btn');
    const claimBtn = document.getElementById('claim-reward-btn');

    if (!input || !outputEl) return;

    const stored = normalizeRefCode(localStorage.getItem('ytf_my_ref_code'));
    const fallbackCode =
      stored ||
      'YTF-' + Math.random().toString(36).substring(2, 8).toUpperCase();
    input.value = fallbackCode;
    localStorage.setItem('ytf_my_ref_code', fallbackCode);

    const refreshLinks = () => {
      const code = normalizeRefCode(input.value) || fallbackCode;
      localStorage.setItem('ytf_my_ref_code', code);
      const url = `${CONFIG.landingUrl}?ref=${encodeURIComponent(code)}`;
      outputEl.textContent = url;

      const shareText =
        `Try YT Flow — 100% Ad-Free YouTube Video & MP3 Downloader APK for Android! ` +
        `(4K/1080p, Hindi Dubbed Audio Selector, Selective Batch Playlist & 320kbps MP3).\n` +
        `My Referral Code: ${code}\nDownload APK: ${url}`;

      if (waBtn) {
        waBtn.href = `https://wa.me/?text=${encodeURIComponent(shareText)}`;
      }
      if (tgShareBtn) {
        tgShareBtn.href = `https://t.me/share/url?url=${encodeURIComponent(url)}&text=${encodeURIComponent(shareText)}`;
      }
      if (claimBtn) {
        const claimMsg = `Hi Ashish, I referred 5 friends to YT Flow Pro using code ${code}. Please verify and send my Free Lifetime Pro key!`;
        claimBtn.href = `${CONFIG.telegramUrl}?text=${encodeURIComponent(claimMsg)}`;
      }
      return { code, url };
    };

    if (genBtn) {
      genBtn.addEventListener('click', () => {
        const { code } = refreshLinks();
        input.value = code;
        showToast(`Invite link ready (${code})`);
      });
    }

    input.addEventListener('input', refreshLinks);

    if (copyLinkBtn) {
      copyLinkBtn.addEventListener('click', () => {
        const { url } = refreshLinks();
        copyText(url, 'Invite link');
      });
    }

    refreshLinks();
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
