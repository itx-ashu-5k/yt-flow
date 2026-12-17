import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Pure-Dart cryptography (SHA-256, HMAC, PBKDF2-HMAC-SHA256, ECDSA P-256)
/// plus Win32 DPAPI & MachineGuid helpers for Windows Desktop.
class WinCrypto {
  WinCrypto._();

  static const String proPublicSpkiB64 =
      'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE3+OuyQU4x5/myGFaL7q52RwXlalZXwijUhF8oyuF3/HZAd+yi84N6E1a+xAnDx+BWXRP+CgyN/+iqIU5i4skJw==';

  // NIST P-256 / secp256r1 domain constants
  static final BigInt _p = BigInt.parse(
    'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
    radix: 16,
  );
  static final BigInt _a = _p - BigInt.from(3);
  static final BigInt _b = BigInt.parse(
    '5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b',
    radix: 16,
  );
  static final BigInt _gx = BigInt.parse(
    '6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296',
    radix: 16,
  );
  static final BigInt _gy = BigInt.parse(
    '4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5',
    radix: 16,
  );
  static final BigInt _n = BigInt.parse(
    'ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551',
    radix: 16,
  );

  static const List<int> _k256 = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  static Uint8List sha256(List<int> input) {
    final len = input.length;
    final bitLen = len * 8;
    final totalLen = ((len + 9 + 63) ~/ 64) * 64;
    final buf = Uint8List(totalLen);
    buf.setRange(0, len, input);
    buf[len] = 0x80;
    for (int i = 0; i < 8; i++) {
      buf[totalLen - 1 - i] = (bitLen >> (i * 8)) & 0xFF;
    }

    int h0 = 0x6a09e667;
    int h1 = 0xbb67ae85;
    int h2 = 0x3c6ef372;
    int h3 = 0xa54ff53a;
    int h4 = 0x510e527f;
    int h5 = 0x9b05688c;
    int h6 = 0x1f83d9ab;
    int h7 = 0x5be0cd19;

    final w = Uint32List(64);
    for (int offset = 0; offset < totalLen; offset += 64) {
      for (int i = 0; i < 16; i++) {
        final j = offset + i * 4;
        w[i] = ((buf[j] << 24) |
                (buf[j + 1] << 16) |
                (buf[j + 2] << 8) |
                buf[j + 3]) &
            0xFFFFFFFF;
      }
      for (int i = 16; i < 64; i++) {
        final w15 = w[i - 15];
        final s0 = _rotr32(w15, 7) ^ _rotr32(w15, 18) ^ (w15 >>> 3);
        final w2 = w[i - 2];
        final s1 = _rotr32(w2, 17) ^ _rotr32(w2, 19) ^ (w2 >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
      }

      int a = h0;
      int b = h1;
      int c = h2;
      int d = h3;
      int e = h4;
      int f = h5;
      int g = h6;
      int h = h7;

      for (int i = 0; i < 64; i++) {
        final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
        final ch = (e & f) ^ ((~e) & g);
        final temp1 = (h + s1 + ch + _k256[i] + w[i]) & 0xFFFFFFFF;
        final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xFFFFFFFF;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xFFFFFFFF;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xFFFFFFFF;
      }

      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
      h5 = (h5 + f) & 0xFFFFFFFF;
      h6 = (h6 + g) & 0xFFFFFFFF;
      h7 = (h7 + h) & 0xFFFFFFFF;
    }

    final out = Uint8List(32);
    final words = [h0, h1, h2, h3, h4, h5, h6, h7];
    for (int i = 0; i < 8; i++) {
      final v = words[i];
      out[i * 4] = (v >>> 24) & 0xFF;
      out[i * 4 + 1] = (v >>> 16) & 0xFF;
      out[i * 4 + 2] = (v >>> 8) & 0xFF;
      out[i * 4 + 3] = v & 0xFF;
    }
    return out;
  }

  static int _rotr32(int x, int n) =>
      (((x & 0xFFFFFFFF) >>> n) | ((x << (32 - n)) & 0xFFFFFFFF)) & 0xFFFFFFFF;

  static Uint8List hmacSha256(List<int> key, List<int> message) {
    final blockKey = Uint8List(64);
    if (key.length > 64) {
      final hashed = sha256(key);
      blockKey.setRange(0, hashed.length, hashed);
    } else {
      blockKey.setRange(0, key.length, key);
    }

    final oPad = Uint8List(64 + 32);
    final iPad = Uint8List(64 + message.length);
    for (int i = 0; i < 64; i++) {
      oPad[i] = blockKey[i] ^ 0x5c;
      iPad[i] = blockKey[i] ^ 0x36;
    }
    iPad.setRange(64, 64 + message.length, message);
    final inner = sha256(iPad);
    oPad.setRange(64, 96, inner);
    return sha256(oPad);
  }

  static Uint8List pbkdf2HmacSha256({
    required String password,
    required List<int> salt,
    int iterations = 120000,
    int dkLen = 32,
  }) {
    final pwdBytes = utf8.encode(password);
    final blockCount = (dkLen + 31) ~/ 32;
    final out = Uint8List(blockCount * 32);
    for (int blockIdx = 1; blockIdx <= blockCount; blockIdx++) {
      final saltBlock = Uint8List(salt.length + 4);
      saltBlock.setRange(0, salt.length, salt);
      saltBlock[salt.length] = (blockIdx >> 24) & 0xFF;
      saltBlock[salt.length + 1] = (blockIdx >> 16) & 0xFF;
      saltBlock[salt.length + 2] = (blockIdx >> 8) & 0xFF;
      saltBlock[salt.length + 3] = blockIdx & 0xFF;

      var u = hmacSha256(pwdBytes, saltBlock);
      final t = Uint8List.fromList(u);
      for (int i = 1; i < iterations; i++) {
        u = hmacSha256(pwdBytes, u);
        for (int j = 0; j < 32; j++) {
          t[j] ^= u[j];
        }
      }
      out.setRange((blockIdx - 1) * 32, blockIdx * 32, t);
    }
    return Uint8List.sublistView(out, 0, dkLen);
  }

  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Verifies an ASN.1 DER-encoded ECDSA P-256 signature ("SHA256withECDSA")
  /// against an X.509 SPKI Base64 public key.
  static bool verifyEcdsaP256Spki({
    required String spkiPublicKeyBase64,
    required List<int> messageBytes,
    required List<int> derSignature,
  }) {
    final point = _decodeSpkiPublicPoint(spkiPublicKeyBase64);
    if (point == null) return false;

    final sig = _decodeDerSignature(derSignature);
    if (sig == null) return false;
    final r = sig.$1;
    final s = sig.$2;
    if (r <= BigInt.zero || r >= _n || s <= BigInt.zero || s >= _n) {
      return false;
    }

    final digest = sha256(messageBytes);
    final z = _bytesToBigInt(digest);
    final w = s.modInverse(_n);
    final u1 = (z * w) % _n;
    final u2 = (r * w) % _n;

    final g = _EcPoint(_gx, _gy);
    final p1 = _scalarMult(g, u1);
    final p2 = _scalarMult(point, u2);
    final sum = _pointAdd(p1, p2);
    if (sum == null) return false;

    return (sum.x % _n) == r;
  }

  static _EcPoint? _decodeSpkiPublicPoint(String spkiB64) {
    try {
      final raw = base64Decode(spkiB64.trim());
      if (raw.length < 65) return null;
      final pointOffset = raw.length - 65;
      if (raw[pointOffset] != 0x04) return null;
      final qx = _bytesToBigInt(raw.sublist(pointOffset + 1, pointOffset + 33));
      final qy = _bytesToBigInt(raw.sublist(pointOffset + 33, raw.length));
      if (qx <= BigInt.zero || qx >= _p || qy <= BigInt.zero || qy >= _p) {
        return null;
      }
      final lhs = (qy * qy) % _p;
      final rhs = (qx.modPow(BigInt.from(3), _p) + (_a * qx) + _b) % _p;
      if (lhs != rhs) return null;
      return _EcPoint(qx, qy);
    } catch (_) {
      return null;
    }
  }

  static (BigInt, BigInt)? _decodeDerSignature(List<int> der) {
    if (der.length < 8 || der[0] != 0x30) return null;
    int offset = 1;
    final seqLen = _readDerLength(der, offset);
    if (seqLen == null) return null;
    offset += seqLen.$2;
    if (offset + seqLen.$1 != der.length) return null;

    if (offset >= der.length || der[offset] != 0x02) return null;
    offset++;
    final rLenInfo = _readDerLength(der, offset);
    if (rLenInfo == null) return null;
    offset += rLenInfo.$2;
    if (offset + rLenInfo.$1 > der.length || rLenInfo.$1 <= 0) return null;
    final r = _bytesToBigInt(der.sublist(offset, offset + rLenInfo.$1));
    offset += rLenInfo.$1;

    if (offset >= der.length || der[offset] != 0x02) return null;
    offset++;
    final sLenInfo = _readDerLength(der, offset);
    if (sLenInfo == null) return null;
    offset += sLenInfo.$2;
    if (offset + sLenInfo.$1 != der.length || sLenInfo.$1 <= 0) return null;
    final s = _bytesToBigInt(der.sublist(offset, offset + sLenInfo.$1));
    return (r, s);
  }

  static (int, int)? _readDerLength(List<int> data, int offset) {
    if (offset >= data.length) return null;
    final first = data[offset];
    if ((first & 0x80) == 0) return (first, 1);
    final numBytes = first & 0x7F;
    if (numBytes == 0 || numBytes > 3 || offset + 1 + numBytes > data.length) {
      return null;
    }
    int len = 0;
    for (int i = 0; i < numBytes; i++) {
      len = (len << 8) | (data[offset + 1 + i] & 0xFF);
    }
    return (len, 1 + numBytes);
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b & 0xFF);
    }
    return result;
  }

  static _EcPoint? _pointAdd(_EcPoint? p, _EcPoint? q) {
    if (p == null) return q;
    if (q == null) return p;
    if (p.x == q.x) {
      if ((p.y + q.y) % _p == BigInt.zero) return null;
      return _pointDouble(p);
    }
    final lambda = ((q.y - p.y) % _p) * ((q.x - p.x) % _p).modInverse(_p) % _p;
    final rx = (lambda * lambda - p.x - q.x) % _p;
    final ry = (lambda * (p.x - rx) - p.y) % _p;
    return _EcPoint(rx, ry);
  }

  static _EcPoint? _pointDouble(_EcPoint? p) {
    if (p == null || p.y == BigInt.zero) return null;
    final num = (BigInt.from(3) * p.x * p.x + _a) % _p;
    final den = (BigInt.two * p.y) % _p;
    final lambda = (num * den.modInverse(_p)) % _p;
    final rx = (lambda * lambda - BigInt.two * p.x) % _p;
    final ry = (lambda * (p.x - rx) - p.y) % _p;
    return _EcPoint(rx, ry);
  }

  static _EcPoint? _scalarMult(_EcPoint point, BigInt k) {
    _EcPoint? result;
    _EcPoint? addend = point;
    var scalar = k;
    while (scalar > BigInt.zero) {
      if (scalar.isOdd) {
        result = _pointAdd(result, addend);
      }
      addend = _pointDouble(addend);
      scalar >>= 1;
    }
    return result;
  }

  /// Protects UTF-8 secret text using Windows DPAPI (`CryptProtectData`), falling
  /// back cleanly on non-Windows platforms.
  static String protectSecret(String plainText) {
    if (!Platform.isWindows) {
      return 'B64:${base64Encode(utf8.encode(plainText))}';
    }
    final bytes = utf8.encode(plainText);
    final res = _DpapiBridge.protect(Uint8List.fromList(bytes));
    if (res != null) {
      return 'DPAPI:${base64Encode(res)}';
    }
    return 'B64:${base64Encode(bytes)}';
  }

  static String? unprotectSecret(String encoded) {
    if (encoded.startsWith('DPAPI:')) {
      if (!Platform.isWindows) return null;
      final cipher = base64Decode(encoded.substring(6));
      final plain = _DpapiBridge.unprotect(cipher);
      return plain == null ? null : utf8.decode(plain);
    }
    if (encoded.startsWith('B64:')) {
      return utf8.decode(base64Decode(encoded.substring(4)));
    }
    return null;
  }
}

class _EcPoint {
  final BigInt x;
  final BigInt y;
  const _EcPoint(this.x, this.y);
}

final class _DataBlob extends ffi.Struct {
  @ffi.Uint32()
  external int cbData;
  external ffi.Pointer<ffi.Uint8> pbData;
}

typedef _CryptProtectNative = ffi.Int32 Function(
  ffi.Pointer<_DataBlob> pDataIn,
  ffi.Pointer<ffi.Uint16> szDataDescr,
  ffi.Pointer<_DataBlob> pOptionalEntropy,
  ffi.Pointer<ffi.Void> pvReserved,
  ffi.Pointer<ffi.Void> pPromptStruct,
  ffi.Uint32 dwFlags,
  ffi.Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectDart = int Function(
  ffi.Pointer<_DataBlob>,
  ffi.Pointer<ffi.Uint16>,
  ffi.Pointer<_DataBlob>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<_DataBlob>,
);
typedef _LocalFreeNative = ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Void>);
typedef _LocalFreeDart = ffi.Pointer<ffi.Void> Function(ffi.Pointer<ffi.Void>);

class _DpapiBridge {
  static ffi.DynamicLibrary? _crypt32;
  static ffi.DynamicLibrary? _kernel32;

  static Uint8List? protect(Uint8List input) => _run(input, encrypt: true);
  static Uint8List? unprotect(Uint8List input) => _run(input, encrypt: false);

  static Uint8List? _run(Uint8List input, {required bool encrypt}) {
    if (!Platform.isWindows) return null;
    try {
      _crypt32 ??= ffi.DynamicLibrary.open('crypt32.dll');
      _kernel32 ??= ffi.DynamicLibrary.open('kernel32.dll');
      final fn = _crypt32!.lookupFunction<_CryptProtectNative, _CryptProtectDart>(
        encrypt ? 'CryptProtectData' : 'CryptUnprotectData',
      );
      final localFree =
          _kernel32!.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');

      final inData = _allocBytes(input);
      final inBlob = _allocBlob(inData, input.length);
      final outBlob = _allocBlob(ffi.nullptr, 0);
      if (inBlob == ffi.nullptr || outBlob == ffi.nullptr) {
        _freeBytes(inData);
        _freeBytes(inBlob.cast<ffi.Uint8>());
        _freeBytes(outBlob.cast<ffi.Uint8>());
        return null;
      }
      try {
        final ok = fn(
          inBlob,
          ffi.nullptr,
          ffi.nullptr,
          ffi.nullptr,
          ffi.nullptr,
          0x01, // CRYPTPROTECT_UI_FORBIDDEN
          outBlob,
        );
        if (ok == 0 || outBlob.ref.pbData == ffi.nullptr) return null;
        try {
          return Uint8List.fromList(
            outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
          );
        } finally {
          localFree(outBlob.ref.pbData.cast<ffi.Void>());
        }
      } finally {
        _freeBytes(inData);
        _freeBytes(inBlob.cast<ffi.Uint8>());
        _freeBytes(outBlob.cast<ffi.Uint8>());
      }
    } catch (_) {
      return null;
    }
  }

  static ffi.Pointer<ffi.Uint8> _allocBytes(List<int> data) {
    final kernel = _kernel32!;
    final alloc = kernel.lookupFunction<
        ffi.Pointer<ffi.Uint8> Function(ffi.Uint32, ffi.IntPtr),
        ffi.Pointer<ffi.Uint8> Function(int, int)>('LocalAlloc');
    final ptr = alloc(0x0040, data.isEmpty ? 1 : data.length);
    if (ptr != ffi.nullptr && data.isNotEmpty) {
      ptr.asTypedList(data.length).setAll(0, data);
    }
    return ptr;
  }

  static ffi.Pointer<_DataBlob> _allocBlob(
    ffi.Pointer<ffi.Uint8> ptr,
    int size,
  ) {
    final kernel = _kernel32!;
    final alloc = kernel.lookupFunction<
        ffi.Pointer<_DataBlob> Function(ffi.Uint32, ffi.IntPtr),
        ffi.Pointer<_DataBlob> Function(int, int)>('LocalAlloc');
    final blob = alloc(0x0040, ffi.sizeOf<_DataBlob>());
    if (blob != ffi.nullptr) {
      blob.ref.cbData = size;
      blob.ref.pbData = ptr;
    }
    return blob;
  }

  static void _freeBytes(ffi.Pointer<ffi.Uint8> ptr) {
    if (ptr == ffi.nullptr) return;
    final free = _kernel32!
        .lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');
    free(ptr.cast<ffi.Void>());
  }
}
