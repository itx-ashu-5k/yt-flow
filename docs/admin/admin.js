(function () {
  'use strict';

  // Public SPKI embedded strictly for verifying imported signing keys & verifying issued tokens.
  // ZERO private keys or passwords ever exist in source control.
  const EXPECTED_PUBLIC_SPKI_B64 =
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE3+OuyQU4x5/myGFaL7q52RwXlalZXwijUhF8oyuF3/HZAd+yi84N6E1a+xAnDx+BWXRP+CgyN/+iqIU5i4skJw==';
  const P256_SPKI_PREFIX_HEX = '3059301306072a8648ce3d020106082a8648ce3d030107034200';
  const CURVE_N = 0xFFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551n;
  const HALF_N = CURVE_N >> 1n;

  const VAULT_STORAGE_KEY = 'ytflow_admin_vault_v1';
  const LEDGER_STORAGE_KEY = 'ytflow_admin_ledger_v1';
  const REFERRAL_TARGET = 5;
  const SESSION_TIMEOUT_SEC = 15 * 60;
  const TOKEN_REGEX = /YTF1\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{20,}/;

  let unlockedSigningKey = null;
  let unlockedPublicKey = null;
  let unlockedVaultAesKey = null;
  let currentVaultMeta = null;
  let ledgerState = { sales: [], referrals: {} };
  let activePlan = 'lifetime';
  let rewardTargetRef = '';
  let sessionRemainingSec = 0;
  let sessionTimerId = null;

  // ---- Theme Toggle (Shared with main site) ----
  function initTheme() {
    const saved = localStorage.getItem('ytf_theme');
    const prefersDark =
      window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
    const theme = saved || (prefersDark ? 'dark' : 'light');
    applyTheme(theme);
    const btn = document.getElementById('theme-toggle');
    if (btn) {
      btn.addEventListener('click', () => {
        const next = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark';
        localStorage.setItem('ytf_theme', next);
        applyTheme(next);
      });
    }
  }

  function applyTheme(theme) {
    document.documentElement.dataset.theme = theme;
    const btn = document.getElementById('theme-toggle');
    if (btn) btn.textContent = theme === 'dark' ? '☀' : '☾';
  }

  function showToast(msg) {
    const el = document.getElementById('toast');
    if (!el) return;
    el.textContent = msg;
    el.hidden = false;
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => {
      el.hidden = true;
    }, 2500);
  }

  function setVisible(id, visible) {
    const el = document.getElementById(id);
    if (!el) return;
    el.hidden = !visible;
  }

  function setMessage(id, text, isError) {
    const el = document.getElementById(id);
    if (!el) return;
    if (!text) {
      el.hidden = true;
      el.textContent = '';
      return;
    }
    el.hidden = false;
    el.className = isError ? 'msg-box error' : 'msg-box';
    el.textContent = text;
  }

  // ---- Byte / Encoding Helpers ----
  function hexToBytes(hex) {
    const clean = String(hex || '').trim().toLowerCase().replace(/^0x/, '');
    if (!clean || clean.length % 2 !== 0 || !/^[0-9a-f]+$/.test(clean)) {
      throw new Error('Invalid hex string');
    }
    const out = new Uint8Array(clean.length / 2);
    for (let i = 0; i < out.length; i++) {
      out[i] = parseInt(clean.slice(i * 2, i * 2 + 2), 16);
    }
    return out;
  }

  function padTo32(bytes) {
    if (bytes.length === 32) return bytes;
    if (bytes.length > 32) {
      return bytes.slice(bytes.length - 32);
    }
    const out = new Uint8Array(32);
    out.set(bytes, 32 - bytes.length);
    return out;
  }

  function b64Encode(bytes) {
    let bin = '';
    for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
    return btoa(bin);
  }

  function b64Decode(b64) {
    const bin = atob(b64.trim());
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function b64uEncode(bytes) {
    return b64Encode(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
  }

  function b64uDecode(str) {
    let norm = String(str || '').replace(/-/g, '+').replace(/_/g, '/');
    while (norm.length % 4 !== 0) norm += '=';
    return b64Decode(norm);
  }

  function bytesToBigInt(bytes) {
    let hex = '';
    for (let i = 0; i < bytes.length; i++) {
      hex += bytes[i].toString(16).padStart(2, '0');
    }
    return hex ? BigInt('0x' + hex) : 0n;
  }

  function bigIntToMinimalBytes(val) {
    let hex = val.toString(16);
    if (hex.length % 2 !== 0) hex = '0' + hex;
    return hexToBytes(hex);
  }

  function bigIntToFixed32(val) {
    return padTo32(bigIntToMinimalBytes(val));
  }

  function encodeDerInteger(val) {
    let body = bigIntToMinimalBytes(val);
    if (body[0] & 0x80) {
      const prefixed = new Uint8Array(body.length + 1);
      prefixed[0] = 0x00;
      prefixed.set(body, 1);
      body = prefixed;
    }
    const out = new Uint8Array(2 + body.length);
    out[0] = 0x02;
    out[1] = body.length;
    out.set(body, 2);
    return out;
  }

  function p1363ToCanonicalDer(raw64) {
    if (!(raw64 instanceof Uint8Array) || raw64.length !== 64) {
      throw new Error('Expected 64-byte P-256 P1363 signature');
    }
    const r = bytesToBigInt(raw64.slice(0, 32));
    let s = bytesToBigInt(raw64.slice(32, 64));
    if (r <= 0n || r >= CURVE_N || s <= 0n || s >= CURVE_N) {
      throw new Error('ECDSA scalar out of curve range');
    }
    if (s > HALF_N) {
      s = CURVE_N - s;
    }
    const rDer = encodeDerInteger(r);
    const sDer = encodeDerInteger(s);
    const der = new Uint8Array(2 + rDer.length + sDer.length);
    der[0] = 0x30;
    der[1] = rDer.length + sDer.length;
    der.set(rDer, 2);
    der.set(sDer, 2 + rDer.length);
    return { der, canonicalP1363: concatBytes(bigIntToFixed32(r), bigIntToFixed32(s)) };
  }

  function derToP1363(der) {
    if (der.length < 8 || der[0] !== 0x30 || der[1] + 2 !== der.length) {
      throw new Error('Invalid DER signature header');
    }
    let idx = 2;
    if (der[idx] !== 0x02) throw new Error('Missing r INTEGER tag');
    const rLen = der[idx + 1];
    const rRaw = der.slice(idx + 2, idx + 2 + rLen);
    idx += 2 + rLen;
    if (idx >= der.length || der[idx] !== 0x02) throw new Error('Missing s INTEGER tag');
    const sLen = der[idx + 1];
    const sRaw = der.slice(idx + 2, idx + 2 + sLen);
    if (idx + 2 + sLen !== der.length) throw new Error('Trailing DER bytes');
    const r = bytesToBigInt(rRaw);
    const s = bytesToBigInt(sRaw);
    if (r <= 0n || r >= CURVE_N || s <= 0n || s >= CURVE_N) {
      throw new Error('Signature scalar out of curve range');
    }
    return concatBytes(bigIntToFixed32(r), bigIntToFixed32(s));
  }

  function concatBytes(a, b) {
    const out = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }

  function randomHex4Bytes() {
    const buf = new Uint8Array(4);
    crypto.getRandomValues(buf);
    return Array.from(buf, (b) => b.toString(16).padStart(2, '0')).join('');
  }

  function normalizeYtfCode(raw) {
    const cleaned = String(raw || '')
      .trim()
      .toUpperCase()
      .replace(/[^A-Z0-9-]/g, '');
    if (!cleaned) return '';
    const prefixed = cleaned.startsWith('YTF-')
      ? cleaned
      : 'YTF-' + cleaned.replace(/^-+/, '');
    if (prefixed === 'YTF-' || prefixed.length < 6) return '';
    return prefixed.slice(0, 20);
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
    ta.focus();
    ta.select();
    try {
      document.execCommand('copy');
      showToast(`${label} copied!`);
    } catch (_) {
      showToast('Copy blocked — select and copy manually.');
    }
    ta.remove();
  }

  // ---- WebCrypto Key Vault & PBKDF2/AES-GCM ----
  async function parseAndValidatePrivateKeyJson(rawText) {
    const parsed = JSON.parse(rawText);
    if (!parsed || typeof parsed !== 'object') {
      throw new Error('JSON must be an object.');
    }

    // Also allow restoring an encrypted .ytfadmin backup bundle cleanly
    if (parsed.vault && parsed.vault.ciphertextB64 && parsed.vault.saltB64) {
      return { isEncryptedBackup: true, bundle: parsed };
    }

    let jwk;
    if (parsed.kty === 'EC' && parsed.crv === 'P-256' && parsed.d && parsed.x && parsed.y) {
      jwk = {
        kty: 'EC',
        crv: 'P-256',
        x: parsed.x,
        y: parsed.y,
        d: parsed.d,
        ext: true,
      };
    } else if (parsed.d_hex && parsed.qx_hex && parsed.qy_hex) {
      const xBytes = padTo32(hexToBytes(parsed.qx_hex));
      const yBytes = padTo32(hexToBytes(parsed.qy_hex));
      const dBytes = padTo32(hexToBytes(parsed.d_hex));
      const spkiPrefix = hexToBytes(P256_SPKI_PREFIX_HEX);
      const spkiFull = new Uint8Array(spkiPrefix.length + 1 + 64);
      spkiFull.set(spkiPrefix, 0);
      spkiFull[spkiPrefix.length] = 0x04;
      spkiFull.set(xBytes, spkiPrefix.length + 1);
      spkiFull.set(yBytes, spkiPrefix.length + 33);
      const computedSpkiB64 = b64Encode(spkiFull);
      if (computedSpkiB64 !== EXPECTED_PUBLIC_SPKI_B64) {
        throw new Error('Imported key public SPKI does NOT match official YT Flow APK key!');
      }
      jwk = {
        kty: 'EC',
        crv: 'P-256',
        x: b64uEncode(xBytes),
        y: b64uEncode(yBytes),
        d: b64uEncode(dBytes),
        ext: true,
      };
    } else {
      throw new Error('Expected ~/.ytflow-keygen/private_key.json fields (d_hex, qx_hex, qy_hex).');
    }

    // Verify public point against EXPECTED_PUBLIC_SPKI_B64 for JWK inputs too
    const pubJwk = { kty: 'EC', crv: 'P-256', x: jwk.x, y: jwk.y, ext: true };
    const pubCryptoKey = await crypto.subtle.importKey(
      'jwk',
      pubJwk,
      { name: 'ECDSA', namedCurve: 'P-256' },
      true,
      ['verify']
    );
    const spkiBuf = new Uint8Array(await crypto.subtle.exportKey('spki', pubCryptoKey));
    const exportedSpkiB64 = b64Encode(spkiBuf);
    if (exportedSpkiB64 !== EXPECTED_PUBLIC_SPKI_B64) {
      throw new Error('Key public SPKI does NOT match the YT Flow app public key!');
    }

    // Ensure private key actually imports for signing
    await crypto.subtle.importKey(
      'jwk',
      jwk,
      { name: 'ECDSA', namedCurve: 'P-256' },
      false,
      ['sign']
    );

    return { isEncryptedBackup: false, jwk, publicSpkiB64: exportedSpkiB64 };
  }

  async function deriveAesKeyFromPassword(password, saltBytes, iterations) {
    const enc = new TextEncoder();
    const baseKey = await crypto.subtle.importKey(
      'raw',
      enc.encode(password),
      'PBKDF2',
      false,
      ['deriveKey']
    );
    return crypto.subtle.deriveKey(
      {
        name: 'PBKDF2',
        salt: saltBytes,
        iterations,
        hash: 'SHA-256',
      },
      baseKey,
      { name: 'AES-GCM', length: 256 },
      false,
      ['encrypt', 'decrypt']
    );
  }

  async function encryptJsonWithAesKey(aesKey, obj) {
    const iv = new Uint8Array(12);
    crypto.getRandomValues(iv);
    const plain = new TextEncoder().encode(JSON.stringify(obj));
    const cipherBuf = await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv },
      aesKey,
      plain
    );
    return {
      ivB64: b64Encode(iv),
      ciphertextB64: b64Encode(new Uint8Array(cipherBuf)),
    };
  }

  async function decryptJsonWithAesKey(aesKey, encObj) {
    const iv = b64Decode(encObj.ivB64);
    const cipher = b64Decode(encObj.ciphertextB64);
    const plainBuf = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv },
      aesKey,
      cipher
    );
    return JSON.parse(new TextDecoder().decode(plainBuf));
  }

  async function getExpectedPublicCryptoKey() {
    if (unlockedPublicKey) return unlockedPublicKey;
    const spki = b64Decode(EXPECTED_PUBLIC_SPKI_B64);
    unlockedPublicKey = await crypto.subtle.importKey(
      'spki',
      spki,
      { name: 'ECDSA', namedCurve: 'P-256' },
      false,
      ['verify']
    );
    return unlockedPublicKey;
  }

  // ---- License Signing & Offline Verification ----
  async function signLockedLicense({ planCode, expEpochSec, deviceCode, keyId }) {
    if (!unlockedSigningKey) throw new Error('Vault is locked.');
    const normDevice = normalizeYtfCode(deviceCode);
    if (!normDevice) throw new Error('Valid Buyer Device ID (YTF-XXXXXXXX) is required.');

    const nowSec = Math.floor(Date.now() / 1000);
    const finalId = (keyId || '').trim() || randomHex4Bytes();
    const payloadObj = {
      p: planCode,
      e: Math.floor(Number(expEpochSec) || 0),
      i: nowSec,
      id: finalId,
      d: normDevice,
    };
    const payloadJson = JSON.stringify(payloadObj);
    const payloadB64 = b64uEncode(new TextEncoder().encode(payloadJson));
    const signingInput = `YTF1.${payloadB64}`;
    const signingBytes = new TextEncoder().encode(signingInput);

    const sigBuf = await crypto.subtle.sign(
      { name: 'ECDSA', hash: 'SHA-256' },
      unlockedSigningKey,
      signingBytes
    );
    const { der, canonicalP1363 } = p1363ToCanonicalDer(new Uint8Array(sigBuf));

    const pubKey = await getExpectedPublicCryptoKey();
    const verified = await crypto.subtle.verify(
      { name: 'ECDSA', hash: 'SHA-256' },
      pubKey,
      canonicalP1363,
      signingBytes
    );
    if (!verified) {
      throw new Error('Post-sign verification failed! Refusing to issue corrupted token.');
    }

    const sigB64 = b64uEncode(der);
    return {
      token: `${signingInput}.${sigB64}`,
      payload: payloadObj,
    };
  }

  async function verifyTokenString(rawText) {
    const match = String(rawText || '').match(TOKEN_REGEX);
    const token = match ? match[0] : String(rawText || '').trim();
    const parts = token.split('.');
    if (parts.length !== 3 || parts[0] !== 'YTF1' || !parts[1] || !parts[2]) {
      throw new Error('Invalid YTF1 token structure.');
    }
    const der = b64uDecode(parts[2]);
    const p1363 = derToP1363(der);
    const signingBytes = new TextEncoder().encode(`YTF1.${parts[1]}`);
    const pubKey = await getExpectedPublicCryptoKey();
    const valid = await crypto.subtle.verify(
      { name: 'ECDSA', hash: 'SHA-256' },
      pubKey,
      p1363,
      signingBytes
    );
    if (!valid) {
      throw new Error('ECDSA P-256 signature verification FAILED (tampered or wrong key).');
    }
    const payload = JSON.parse(new TextDecoder().decode(b64uDecode(parts[1])));
    return { token, payload };
  }

  // ---- Encrypted Ledger Management ----
  async function saveEncryptedLedger() {
    if (!unlockedVaultAesKey) return;
    const sealed = await encryptJsonWithAesKey(unlockedVaultAesKey, ledgerState);
    localStorage.setItem(LEDGER_STORAGE_KEY, JSON.stringify({ v: 1, ...sealed }));
  }

  async function loadEncryptedLedger() {
    const raw = localStorage.getItem(LEDGER_STORAGE_KEY);
    if (!raw || !unlockedVaultAesKey) {
      ledgerState = { sales: [], referrals: {} };
      return;
    }
    try {
      const parsed = JSON.parse(raw);
      const data = await decryptJsonWithAesKey(unlockedVaultAesKey, parsed);
      ledgerState = {
        sales: Array.isArray(data.sales) ? data.sales : [],
        referrals: data.referrals && typeof data.referrals === 'object' ? data.referrals : {},
      };
    } catch (_) {
      ledgerState = { sales: [], referrals: {} };
    }
  }

  function formatEpoch(sec) {
    if (!sec || sec === 0) return 'NEVER (Lifetime)';
    return new Date(sec * 1000).toLocaleString(undefined, {
      year: 'numeric',
      month: 'short',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
    });
  }

  function planLabelFromCode(code) {
    if (code === 'm') return 'Monthly Pro';
    if (code === 'y') return 'Yearly Pro';
    if (code === 'l') return 'Lifetime Pro';
    return 'Pro';
  }

  function renderLedger() {
    const refContainer = document.getElementById('referral-list');
    const salesContainer = document.getElementById('sales-list');
    if (!refContainer || !salesContainer) return;

    refContainer.textContent = '';
    const refEntries = Object.entries(ledgerState.referrals || {}).sort(
      (a, b) => (b[1].sales || []).length - (a[1].sales || []).length
    );

    if (refEntries.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'field-hint';
      empty.textContent = 'No referral credits recorded yet.';
      refContainer.appendChild(empty);
    } else {
      for (const [refCode, entry] of refEntries) {
        const count = Array.isArray(entry.sales) ? entry.sales.length : 0;
        const row = document.createElement('div');
        row.className = 'ledger-row';

        const meta = document.createElement('div');
        meta.className = 'ledger-meta';
        const title = document.createElement('div');
        title.className = 'ledger-title mono';
        title.textContent = `${refCode} — ${count}/${REFERRAL_TARGET} Pro Sales`;
        const sub = document.createElement('div');
        sub.className = 'ledger-sub';
        if (entry.rewardIssued) {
          sub.textContent = `Free Lifetime Reward Issued (Key ID: ${entry.rewardKeyId || 'done'})`;
        } else if (count >= REFERRAL_TARGET) {
          sub.textContent = 'MILESTONE REACHED — Ready for FREE Lifetime Key!';
        } else {
          sub.textContent = `${REFERRAL_TARGET - count} more sale(s) needed for Free Lifetime.`;
        }
        meta.appendChild(title);
        meta.appendChild(sub);
        row.appendChild(meta);

        if (!entry.rewardIssued && count >= REFERRAL_TARGET) {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'btn btn-primary btn-sm';
          btn.textContent = 'Prepare Reward Key';
          btn.addEventListener('click', () => {
            selectPlan('lifetime');
            rewardTargetRef = refCode;
            const noteInput = document.getElementById('gen-note');
            if (noteInput) noteInput.value = `5/5 Referral Reward for ${refCode}`;
            const tag = document.getElementById('gen-reward-tag');
            if (tag) tag.textContent = `Reward Mode: Issuing 5/5 Free Lifetime for ${refCode} — enter their Device ID above.`;
            const devInput = document.getElementById('gen-device');
            if (devInput) {
              devInput.value = refCode;
              devInput.focus();
            }
            showToast(`Pre-filled Free Lifetime Reward for ${refCode}`);
          });
          row.appendChild(btn);
        }

        refContainer.appendChild(row);
      }
    }

    salesContainer.textContent = '';
    const query = (document.getElementById('ledger-search')?.value || '').trim().toLowerCase();
    const filteredSales = (ledgerState.sales || []).filter((s) => {
      if (!query) return true;
      const hay = `${s.device || ''} ${s.keyId || ''} ${s.planLabel || ''} ${s.ref || ''} ${s.note || ''}`.toLowerCase();
      return hay.includes(query);
    });

    if (filteredSales.length === 0) {
      const empty = document.createElement('div');
      empty.className = 'field-hint';
      empty.textContent = query ? 'No matching keys in local ledger.' : 'No keys generated in this browser yet.';
      salesContainer.appendChild(empty);
      return;
    }

    for (const s of filteredSales.slice(0, 40)) {
      const row = document.createElement('div');
      row.className = 'ledger-row';

      const meta = document.createElement('div');
      meta.className = 'ledger-meta';
      const title = document.createElement('div');
      title.className = 'ledger-title';
      title.textContent = `${s.planLabel || s.plan} • ${s.device} (id: ${s.keyId})`;
      const sub = document.createElement('div');
      sub.className = 'ledger-sub';
      const bits = [s.timestamp || ''];
      if (s.ref) bits.push(`Ref: ${s.ref}`);
      if (s.note) bits.push(s.note);
      sub.textContent = bits.filter(Boolean).join(' • ');
      meta.appendChild(title);
      meta.appendChild(sub);
      row.appendChild(meta);

      const actions = document.createElement('div');
      actions.className = 'pill-row';
      const copyBtn = document.createElement('button');
      copyBtn.type = 'button';
      copyBtn.className = 'btn btn-secondary btn-sm';
      copyBtn.textContent = 'Copy Key';
      copyBtn.addEventListener('click', () => copyText(s.token, 'License Key'));
      actions.appendChild(copyBtn);
      row.appendChild(actions);

      salesContainer.appendChild(row);
    }
  }

  // ---- Session Auto-Lock & View Switching ----
  function refreshSessionCountdown() {
    const pill = document.getElementById('session-timer-pill');
    if (!pill) return;
    const mins = Math.floor(sessionRemainingSec / 60).toString().padStart(2, '0');
    const secs = (sessionRemainingSec % 60).toString().padStart(2, '0');
    pill.textContent = `Auto-Lock ${mins}:${secs}`;
  }

  function touchSessionTimer() {
    if (!unlockedSigningKey) return;
    sessionRemainingSec = SESSION_TIMEOUT_SEC;
    refreshSessionCountdown();
  }

  function lockVaultNow(toastMsg) {
    unlockedSigningKey = null;
    unlockedVaultAesKey = null;
    ledgerState = { sales: [], referrals: {} };
    if (sessionTimerId) {
      clearInterval(sessionTimerId);
      sessionTimerId = null;
    }
    const loginPw = document.getElementById('login-pw');
    if (loginPw) loginPw.value = '';
    setVisible('session-timer-pill', false);
    setVisible('lock-now-btn', false);
    showAppropriateScreen();
    if (toastMsg) showToast(toastMsg);
  }

  function startSessionTimer() {
    if (sessionTimerId) clearInterval(sessionTimerId);
    sessionRemainingSec = SESSION_TIMEOUT_SEC;
    setVisible('session-timer-pill', true);
    setVisible('lock-now-btn', true);
    refreshSessionCountdown();
    sessionTimerId = setInterval(() => {
      sessionRemainingSec -= 1;
      if (sessionRemainingSec <= 0) {
        lockVaultNow('Admin session auto-locked for security.');
      } else {
        refreshSessionCountdown();
      }
    }, 1000);
  }

  function showAppropriateScreen() {
    const vaultRaw = localStorage.getItem(VAULT_STORAGE_KEY);
    if (!vaultRaw) {
      setVisible('setup-view', true);
      setVisible('login-view', false);
      setVisible('console-view', false);
      return;
    }
    try {
      currentVaultMeta = JSON.parse(vaultRaw);
    } catch (_) {
      localStorage.removeItem(VAULT_STORAGE_KEY);
      setVisible('setup-view', true);
      setVisible('login-view', false);
      setVisible('console-view', false);
      return;
    }
    if (unlockedSigningKey && unlockedVaultAesKey) {
      setVisible('setup-view', false);
      setVisible('login-view', false);
      setVisible('console-view', true);
    } else {
      setVisible('setup-view', false);
      setVisible('login-view', true);
      setVisible('console-view', false);
    }
  }

  // ---- Setup Flow ----
  function initSetupFlow() {
    const keyInput = document.getElementById('setup-key-input');
    const fileInput = document.getElementById('setup-file-input');
    const spkiStatus = document.getElementById('setup-spki-status');
    const pwFields = document.getElementById('setup-password-fields');
    const saveBtn = document.getElementById('setup-save-btn');
    let stagedBackupBundle = null;

    async function inspectRawInput() {
      const text = (keyInput.value || '').trim();
      setMessage('setup-error', '');
      stagedBackupBundle = null;
      if (pwFields) pwFields.hidden = false;
      if (!text) {
        if (spkiStatus) spkiStatus.textContent = 'Waiting for key JSON — verifies against official YT Flow App Public SPKI automatically.';
        return;
      }
      try {
        const res = await parseAndValidatePrivateKeyJson(text);
        if (res.isEncryptedBackup) {
          stagedBackupBundle = res.bundle;
          if (pwFields) pwFields.hidden = true;
          if (spkiStatus) spkiStatus.textContent = '✓ Encrypted Backup detected — tap button below to restore, then login with your backup password.';
        } else {
          if (spkiStatus) spkiStatus.textContent = '✓ Verified: Private key matches Official YT Flow App Public SPKI!';
        }
      } catch (err) {
        if (spkiStatus) spkiStatus.textContent = `⚠ ${err.message}`;
      }
    }

    if (keyInput) keyInput.addEventListener('input', inspectRawInput);

    if (fileInput) {
      fileInput.addEventListener('change', () => {
        const file = fileInput.files && fileInput.files[0];
        if (!file) return;
        const reader = new FileReader();
        reader.onload = () => {
          if (keyInput) {
            keyInput.value = String(reader.result || '');
            inspectRawInput();
          }
        };
        reader.readAsText(file);
      });
    }

    if (saveBtn) {
      saveBtn.addEventListener('click', async () => {
        setMessage('setup-error', '');
        const text = (keyInput?.value || '').trim();
        if (!text) {
          setMessage('setup-error', 'Paste your private_key.json or encrypted backup JSON first.', true);
          return;
        }
        try {
          const parsed = await parseAndValidatePrivateKeyJson(text);
          if (parsed.isEncryptedBackup) {
            localStorage.setItem(VAULT_STORAGE_KEY, JSON.stringify(parsed.bundle.vault));
            if (parsed.bundle.ledger) {
              localStorage.setItem(LEDGER_STORAGE_KEY, JSON.stringify(parsed.bundle.ledger));
            }
            keyInput.value = '';
            showAppropriateScreen();
            showToast('Encrypted backup restored! Enter your password to unlock.');
            return;
          }

          const pw = (document.getElementById('setup-pw')?.value || '').trim();
          const pw2 = (document.getElementById('setup-pw-confirm')?.value || '').trim();
          if (pw.length < 6) {
            setMessage('setup-error', 'Admin password must be at least 6 characters.', true);
            return;
          }
          if (pw !== pw2) {
            setMessage('setup-error', 'Passwords do not match.', true);
            return;
          }

          saveBtn.disabled = true;
          saveBtn.textContent = 'Encrypting Vault...';

          const salt = new Uint8Array(16);
          crypto.getRandomValues(salt);
          const iterations = 250000;
          const aesKey = await deriveAesKeyFromPassword(pw, salt, iterations);
          const sealed = await encryptJsonWithAesKey(aesKey, { jwk: parsed.jwk });

          const vaultRecord = {
            v: 1,
            iterations,
            saltB64: b64Encode(salt),
            ivB64: sealed.ivB64,
            ciphertextB64: sealed.ciphertextB64,
            publicSpkiB64: parsed.publicSpkiB64,
            createdAt: Math.floor(Date.now() / 1000),
          };
          localStorage.setItem(VAULT_STORAGE_KEY, JSON.stringify(vaultRecord));

          unlockedVaultAesKey = aesKey;
          unlockedSigningKey = await crypto.subtle.importKey(
            'jwk',
            parsed.jwk,
            { name: 'ECDSA', namedCurve: 'P-256' },
            false,
            ['sign']
          );
          await loadEncryptedLedger();
          await saveEncryptedLedger();

          // Scrub raw setup inputs immediately
          keyInput.value = '';
          document.getElementById('setup-pw').value = '';
          document.getElementById('setup-pw-confirm').value = '';

          showAppropriateScreen();
          startSessionTimer();
          renderLedger();
          showToast('Encrypted vault created & unlocked!');
        } catch (err) {
          setMessage('setup-error', err.message || 'Could not set up encrypted vault.', true);
        } finally {
          saveBtn.disabled = false;
          saveBtn.textContent = 'Encrypt & Unlock Admin Vault';
        }
      });
    }
  }

  // ---- Login Flow ----
  function initLoginFlow() {
    const form = document.getElementById('login-form');
    const resetBtn = document.getElementById('reset-vault-btn');
    const lockNowBtn = document.getElementById('lock-now-btn');

    if (form) {
      form.addEventListener('submit', async (ev) => {
        ev.preventDefault();
        setMessage('login-error', '');
        const pw = (document.getElementById('login-pw')?.value || '').trim();
        if (!pw) {
          setMessage('login-error', 'Enter your Admin Password.', true);
          return;
        }
        const btn = document.getElementById('login-submit-btn');
        if (btn) {
          btn.disabled = true;
          btn.textContent = 'Decrypting...';
        }
        try {
          const vault = JSON.parse(localStorage.getItem(VAULT_STORAGE_KEY) || '{}');
          const salt = b64Decode(vault.saltB64);
          const aesKey = await deriveAesKeyFromPassword(pw, salt, vault.iterations || 250000);
          const decrypted = await decryptJsonWithAesKey(aesKey, vault);
          if (!decrypted || !decrypted.jwk) {
            throw new Error('Corrupted vault contents.');
          }
          const signingKey = await crypto.subtle.importKey(
            'jwk',
            decrypted.jwk,
            { name: 'ECDSA', namedCurve: 'P-256' },
            false,
            ['sign']
          );
          await getExpectedPublicCryptoKey();

          unlockedVaultAesKey = aesKey;
          unlockedSigningKey = signingKey;
          document.getElementById('login-pw').value = '';

          await loadEncryptedLedger();
          showAppropriateScreen();
          startSessionTimer();
          renderLedger();
          showToast('Vault unlocked!');
        } catch (_) {
          setMessage('login-error', 'Incorrect password or corrupted browser vault.', true);
        } finally {
          if (btn) {
            btn.disabled = false;
            btn.textContent = 'Unlock Key Generator';
          }
        }
      });
    }

    if (resetBtn) {
      resetBtn.addEventListener('click', () => {
        if (!resetBtn.dataset.armed) {
          resetBtn.dataset.armed = '1';
          resetBtn.textContent = 'Tap Again to Confirm Reset';
          setTimeout(() => {
            delete resetBtn.dataset.armed;
            resetBtn.textContent = 'Reset / Replace Browser Vault';
          }, 4000);
          return;
        }
        delete resetBtn.dataset.armed;
        resetBtn.textContent = 'Reset / Replace Browser Vault';
        localStorage.removeItem(VAULT_STORAGE_KEY);
        localStorage.removeItem(LEDGER_STORAGE_KEY);
        showAppropriateScreen();
        showToast('Browser vault cleared.');
      });
    }

    if (lockNowBtn) {
      lockNowBtn.addEventListener('click', () => lockVaultNow('Vault locked.'));
    }
  }

  // ---- Admin Console & Generator ----
  function selectPlan(planKey) {
    activePlan = planKey;
    document.querySelectorAll('#admin-plan-tabs .plan-btn').forEach((btn) => {
      btn.classList.toggle('active', btn.dataset.plan === planKey);
    });
    setVisible('custom-days-wrap', planKey === 'custom');
  }

  function parseTelegramPaymentText() {
    const raw = (document.getElementById('tg-paste-input')?.value || '').trim();
    if (!raw) return;

    const lower = raw.toLowerCase();
    if (lower.includes('lifetime') || raw.includes('299')) {
      selectPlan('lifetime');
    } else if (lower.includes('yearly') || raw.includes('199')) {
      selectPlan('yearly');
    } else if (lower.includes('monthly') || raw.includes('29')) {
      selectPlan('monthly');
    }

    const devMatch =
      raw.match(/Device\s*ID\s*[:=]\s*(YTF-[A-Z0-9-]{4,16})/i) ||
      raw.match(/\[(YTF-[A-Z0-9-]{4,16})\]/i);
    if (devMatch && devMatch[1]) {
      document.getElementById('gen-device').value = normalizeYtfCode(devMatch[1]);
    } else {
      const anyCodes = raw.match(/YTF-[A-Z0-9-]{4,16}/gi) || [];
      const refMatch = raw.match(/Referred\s*by\s*[:=]\s*(YTF-[A-Z0-9-]{4,16})/i);
      const refVal = refMatch ? normalizeYtfCode(refMatch[1]) : '';
      const firstNonRef = anyCodes.map(normalizeYtfCode).find((c) => c && c !== refVal);
      if (firstNonRef) {
        document.getElementById('gen-device').value = firstNonRef;
      }
    }

    const refExplicit = raw.match(/Referred\s*by\s*[:=]\s*(YTF-[A-Z0-9-]{4,16})/i);
    if (refExplicit && refExplicit[1]) {
      document.getElementById('gen-ref').value = normalizeYtfCode(refExplicit[1]);
    }
    rewardTargetRef = '';
    const tag = document.getElementById('gen-reward-tag');
    if (tag) tag.textContent = 'Leave blank if buyer had no friend referral code.';
    showToast('Extracted payment details!');
  }

  function initAdminConsole() {
    document.querySelectorAll('#admin-plan-tabs .plan-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        touchSessionTimer();
        selectPlan(btn.dataset.plan || 'lifetime');
      });
    });

    const tgPasteBtn = document.getElementById('parse-tg-btn');
    const tgPasteInput = document.getElementById('tg-paste-input');
    if (tgPasteBtn) tgPasteBtn.addEventListener('click', parseTelegramPaymentText);
    if (tgPasteInput) {
      tgPasteInput.addEventListener('paste', () => {
        setTimeout(parseTelegramPaymentText, 20);
      });
    }

    const generateBtn = document.getElementById('generate-key-btn');
    if (generateBtn) {
      generateBtn.addEventListener('click', async () => {
        touchSessionTimer();
        setMessage('gen-error', '');

        const deviceRaw = document.getElementById('gen-device')?.value || '';
        const normDevice = normalizeYtfCode(deviceRaw);
        if (!normDevice) {
          setMessage('gen-error', 'Valid Buyer Device ID (e.g. YTF-ZEFSU5VM) is required for 1-Device Lock.', true);
          return;
        }

        const refCode = normalizeYtfCode(document.getElementById('gen-ref')?.value || '');
        const note = (document.getElementById('gen-note')?.value || '').trim();
        const customKeyId = (document.getElementById('gen-key-id')?.value || '').trim();
        const nowSec = Math.floor(Date.now() / 1000);

        let planCode = 'l';
        let expSec = 0;
        if (activePlan === 'monthly') {
          planCode = 'm';
          expSec = nowSec + 30 * 86400;
        } else if (activePlan === 'yearly') {
          planCode = 'y';
          expSec = nowSec + 365 * 86400;
        } else if (activePlan === 'lifetime') {
          planCode = 'l';
          expSec = 0;
        } else if (activePlan === 'custom') {
          const days = parseInt(document.getElementById('gen-custom-days')?.value || '0', 10);
          if (!days || days <= 0) {
            setMessage('gen-error', 'Enter a valid number of days for custom plan.', true);
            return;
          }
          planCode = days <= 45 ? 'm' : 'y';
          expSec = nowSec + days * 86400;
        }

        generateBtn.disabled = true;
        generateBtn.textContent = 'Signing & Verifying...';
        try {
          const { token, payload } = await signLockedLicense({
            planCode,
            expEpochSec: expSec,
            deviceCode: normDevice,
            keyId: customKeyId,
          });

          const planTitle = planLabelFromCode(payload.p);
          const expiryLabel = formatEpoch(payload.e);
          const timestampStr = new Date().toLocaleString();

          ledgerState.sales.unshift({
            keyId: payload.id,
            plan: activePlan,
            planLabel: planTitle,
            device: normDevice,
            exp: payload.e,
            ref: refCode,
            note,
            timestamp: timestampStr,
            token,
          });

          if (refCode) {
            const entry = ledgerState.referrals[refCode] || {
              sales: [],
              rewardIssued: false,
              rewardKeyId: '',
            };
            entry.sales.push({
              keyId: payload.id,
              device: normDevice,
              plan: activePlan,
              note,
              timestamp: timestampStr,
            });
            ledgerState.referrals[refCode] = entry;
          }

          if (rewardTargetRef && activePlan === 'lifetime') {
            const rEntry = ledgerState.referrals[rewardTargetRef] || {
              sales: [],
              rewardIssued: false,
              rewardKeyId: '',
            };
            rEntry.rewardIssued = true;
            rEntry.rewardKeyId = payload.id;
            ledgerState.referrals[rewardTargetRef] = rEntry;
            rewardTargetRef = '';
            const tag = document.getElementById('gen-reward-tag');
            if (tag) tag.textContent = 'Leave blank if buyer had no friend referral code.';
          }

          await saveEncryptedLedger();
          renderLedger();

          const replyMsg =
            `Thanks for upgrading to YT Flow ${planTitle}!\n\n` +
            `Locked Device: ${normDevice} (1 Device Only)\n` +
            `Validity: ${expiryLabel}\n\n` +
            `Your License Key:\n${token}\n\n` +
            `Tip: Just copy this full message and open YT Flow — 1-Tap Activate will pop up automatically!`;

          setVisible('gen-output-card', true);
          document.getElementById('out-meta-pill').textContent =
            `✓ Verified ${planTitle} • ${normDevice} • id:${payload.id}`;
          document.getElementById('out-token-box').textContent = token;
          document.getElementById('out-reply-preview').value = replyMsg;
          document.getElementById('send-tg-reply-btn').href =
            `https://t.me/share/url?url=${encodeURIComponent('https://itx-ashu-5k.github.io/yt-flow/')}&text=${encodeURIComponent(replyMsg)}`;

          document.getElementById('gen-key-id').value = '';
          showToast('1-Device Locked Key generated & verified!');
        } catch (err) {
          setMessage('gen-error', err.message || 'Key signing failed.', true);
        } finally {
          generateBtn.disabled = false;
          generateBtn.textContent = 'Generate Locked Key';
        }
      });
    }

    document.getElementById('copy-raw-key-btn')?.addEventListener('click', () => {
      const val = document.getElementById('out-token-box')?.textContent || '';
      if (val) copyText(val, 'License Key');
    });
    document.getElementById('copy-reply-btn')?.addEventListener('click', () => {
      const val = document.getElementById('out-reply-preview')?.value || '';
      if (val) copyText(val, 'Buyer Reply Message');
    });

    document.getElementById('verify-key-btn')?.addEventListener('click', async () => {
      touchSessionTimer();
      const raw = document.getElementById('verify-input')?.value || '';
      if (!raw.trim()) {
        setMessage('verify-result', 'Paste a YTF1... key to inspect & verify.', true);
        return;
      }
      try {
        const { payload } = await verifyTokenString(raw);
        const nowSec = Math.floor(Date.now() / 1000);
        const expired = payload.e > 0 && nowSec > payload.e;
        const dev = normalizeYtfCode(payload.d || '');
        const lockText = dev ? `Locked to ${dev}` : 'MISSING DEVICE ID (Rejected by v1.9.3+)';
        const statusText = expired ? 'EXPIRED' : 'ACTIVE';
        setMessage(
          'verify-result',
          `✓ VALID SIGNATURE • ${planLabelFromCode(payload.p)} • id:${payload.id} • ${lockText} • Expires: ${formatEpoch(payload.e)} • Status: ${statusText}`,
          !dev || expired
        );
      } catch (err) {
        setMessage('verify-result', `✗ ${err.message || 'Invalid license key.'}`, true);
      }
    });

    document.getElementById('ledger-search')?.addEventListener('input', () => {
      touchSessionTimer();
      renderLedger();
    });

    document.getElementById('export-backup-btn')?.addEventListener('click', () => {
      touchSessionTimer();
      const vaultRaw = localStorage.getItem(VAULT_STORAGE_KEY);
      if (!vaultRaw) return;
      const ledgerRaw = localStorage.getItem(LEDGER_STORAGE_KEY);
      const bundle = {
        format: 'ytflow_admin_backup_v1',
        exportedAt: Math.floor(Date.now() / 1000),
        vault: JSON.parse(vaultRaw),
        ledger: ledgerRaw ? JSON.parse(ledgerRaw) : null,
      };
      const blob = new Blob([JSON.stringify(bundle, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `ytflow-admin-backup-${new Date().toISOString().slice(0, 10)}.ytfadmin.json`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
      showToast('Encrypted vault & ledger backup downloaded!');
    });

    document.getElementById('import-backup-input')?.addEventListener('change', (ev) => {
      const file = ev.target.files && ev.target.files[0];
      if (!file) return;
      const reader = new FileReader();
      reader.onload = () => {
        try {
          const bundle = JSON.parse(String(reader.result || ''));
          if (!bundle || !bundle.vault || !bundle.vault.ciphertextB64) {
            throw new Error('Invalid .ytfadmin backup file.');
          }
          localStorage.setItem(VAULT_STORAGE_KEY, JSON.stringify(bundle.vault));
          if (bundle.ledger) {
            localStorage.setItem(LEDGER_STORAGE_KEY, JSON.stringify(bundle.ledger));
          }
          lockVaultNow('Backup restored! Login with the backup password.');
        } catch (err) {
          showToast(err.message || 'Could not import backup.');
        }
      };
      reader.readAsText(file);
    });
  }

  function initPasswordToggles() {
    document.querySelectorAll('.toggle-pw-btn').forEach((btn) => {
      btn.addEventListener('click', () => {
        const target = document.getElementById(btn.dataset.target);
        if (!target) return;
        const isPw = target.type === 'password';
        target.type = isPw ? 'text' : 'password';
        btn.textContent = isPw ? '🙈' : '👁';
      });
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    initTheme();
    initPasswordToggles();

    if (!window.crypto || !window.crypto.subtle) {
      setVisible('crypto-warning', true);
      return;
    }

    initSetupFlow();
    initLoginFlow();
    initAdminConsole();
    showAppropriateScreen();
  });
})();
