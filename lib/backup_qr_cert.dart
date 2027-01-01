import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:pointycastle/asymmetric/api.dart';
import 'package:pointycastle/key_generators/api.dart';
import 'package:pointycastle/key_generators/rsa_key_generator.dart';
import 'package:pointycastle/random/fortuna_random.dart';
import 'package:pointycastle/signers/rsa_signer.dart';

/// 每次二维码备份传输现场生成的临时自签证书（私钥只驻留内存，结束即销毁）。
///
/// 与「全 App 共用一张内置证书」相比：指纹随本次二维码 `#fp=` 片段传递，
/// 导入端只认这一次的证书，反编译 APK 也拿不到任何可复用的私钥。
class EphemeralBackupCert {
  final String certPem;
  final String keyPem;

  /// 本次证书 DER 的 SHA-256 十六进制（64 位小写），放入二维码片段供导入端 pinning。
  final String fingerprint;

  const EphemeralBackupCert(this.certPem, this.keyPem, this.fingerprint);
}

const _oidSha256WithRsa = '1.2.840.113549.1.1.11';
const _oidRsaEncryption = '1.2.840.113549.1.1.1';
const _oidCommonName = '2.5.4.3';
const _sha256WithRsaSignerOid = '0609608648016503040201';
const _certValidHours = 24;

/// 生成一张 2048 位 RSA 自签 X.509 v3 证书及 PKCS#8 私钥。
EphemeralBackupCert generateEphemeralBackupCert() {
  final rand = FortunaRandom()
    ..seed(KeyParameter(Uint8List.fromList(
      List<int>.generate(32, (_) => Random.secure().nextInt(256)),
    )));
  final gen = RSAKeyGenerator()
    ..init(ParametersWithRandom(
      RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
      rand,
    ));
  final pair = gen.generateKeyPair();
  final pub = pair.publicKey as RSAPublicKey;
  final priv = pair.privateKey as RSAPrivateKey;

  final now = DateTime.now().toUtc();
  final serial = BigInt.parse(
    List<int>.generate(16, (_) => Random.secure().nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(),
    radix: 16,
  );

  final algId = _seq([
    ..._oid(_oidSha256WithRsa),
    ..._der(0x05, const []),
  ]);
  final name = _seq([
    ..._set([
      ..._seq([
        ..._oid(_oidCommonName),
        ..._utf8('shixue-backup-ephemeral'),
      ]),
    ]),
  ]);
  final spki = _seq([
    ..._seq([
      ..._oid(_oidRsaEncryption),
      ..._der(0x05, const []),
    ]),
    ..._bitString(_pkcs1PublicKey(pub)),
  ]);

  final tbs = _seq([
    ..._der(0xa0, _int(BigInt.from(2))),
    ..._int(serial),
    ...algId,
    ...name,
    ..._seq([
      ..._utcTime(now),
      ..._utcTime(now.add(const Duration(hours: _certValidHours))),
    ]),
    ...name,
    ...spki,
  ]);

  final signer = RSASigner(SHA256Digest(), _sha256WithRsaSignerOid)
    ..init(true, PrivateKeyParameter<RSAPrivateKey>(priv));
  final sig = signer.generateSignature(Uint8List.fromList(tbs)).bytes;
  final certDer = _seq([...tbs, ...algId, ..._bitString(sig)]);

  return EphemeralBackupCert(
    _pem('CERTIFICATE', certDer),
    _pem('PRIVATE KEY', _pkcs8PrivateKey(priv)),
    sha256.convert(certDer).toString().toLowerCase(),
  );
}

/// 证书 PEM 转 DER 字节，用于计算导入端 pinning 的指纹。
Uint8List certDerFromPem(String pem) {
  final body = pem
      .split('\n')
      .where((l) => !l.trim().startsWith('-----') && l.trim().isNotEmpty)
      .join();
  return base64Decode(body);
}

/// 计算证书 DER 的 SHA-256 十六进制指纹。
String certFingerprint(List<int> certDer) => sha256.convert(certDer).toString().toLowerCase();

/// 常量时间比较两个 64 位十六进制指纹，避免时序侧信道。
bool fingerprintEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

List<int> _pkcs1PublicKey(RSAPublicKey k) => _seq([
      ..._int(k.modulus!),
      ..._int(k.exponent!),
    ]);

List<int> _pkcs8PrivateKey(RSAPrivateKey k) {
  final n = k.modulus!;
  final d = k.privateExponent!;
  final e = k.publicExponent!;
  final p = k.p!;
  final q = k.q!;
  final pkcs1 = _seq([
    ..._int(BigInt.zero),
    ..._int(n),
    ..._int(e),
    ..._int(d),
    ..._int(p),
    ..._int(q),
    ..._int(d % (p - BigInt.one)),
    ..._int(d % (q - BigInt.one)),
    ..._int(q.modInverse(p)),
  ]);
  return _seq([
    ..._int(BigInt.zero),
    ..._seq([
      ..._oid(_oidRsaEncryption),
      ..._der(0x05, const []),
    ]),
    ..._der(0x04, pkcs1),
  ]);
}

String _pem(String label, List<int> der) {
  final b64 = base64Encode(der);
  final buf = StringBuffer('-----BEGIN $label-----\n');
  for (var i = 0; i < b64.length; i += 64) {
    buf.writeln(b64.substring(i, min(i + 64, b64.length)));
  }
  buf.write('-----END $label-----\n');
  return buf.toString();
}

/// DER 长度编码。
List<int> _derLen(int n) {
  if (n < 0x80) return [n];
  final bytes = <int>[];
  var v = n;
  while (v > 0) {
    bytes.insert(0, v & 0xff);
    v >>= 8;
  }
  return [0x80 | bytes.length, ...bytes];
}

List<int> _der(int tag, List<int> content) => [tag, ..._derLen(content.length), ...content];
List<int> _seq(List<int> content) => _der(0x30, content);
List<int> _set(List<int> content) => _der(0x31, content);
List<int> _bitString(List<int> bytes) => _der(0x03, [0x00, ...bytes]);
List<int> _utf8(String s) => _der(0x0c, utf8.encode(s));

/// DER INTEGER（正数，最高位为 1 时补 0x00 表示正号）。
List<int> _int(BigInt v) {
  if (v == BigInt.zero) return _der(0x02, [0]);
  var h = v.toRadixString(16);
  if (h.length.isOdd) h = '0$h';
  final out = <int>[];
  for (var i = 0; i < h.length; i += 2) {
    out.add(int.parse(h.substring(i, i + 2), radix: 16));
  }
  if (out[0] & 0x80 != 0) out.insert(0, 0);
  return _der(0x02, out);
}

List<int> _oid(String dotted) {
  final arcs = dotted.split('.').map(int.parse).toList();
  final out = <int>[40 * arcs[0] + arcs[1]];
  for (final arc in arcs.skip(2)) {
    var v = arc;
    final chunk = <int>[v & 0x7f];
    v >>= 7;
    while (v > 0) {
      chunk.insert(0, 0x80 | (v & 0x7f));
      v >>= 7;
    }
    out.addAll(chunk);
  }
  return _der(0x06, out);
}

/// UTCTime（YYMMDDHHMMSSZ），有效期 24 小时在 2050 年前均适用。
List<int> _utcTime(DateTime t) {
  String p(int n) => n.toString().padLeft(2, '0');
  final s = '${p(t.year % 100)}${p(t.month)}${p(t.day)}'
      '${p(t.hour)}${p(t.minute)}${p(t.second)}Z';
  return _der(0x17, ascii.encode(s));
}
