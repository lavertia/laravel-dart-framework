import 'dart:io';
import 'dart:typed_data';

import 'package:aws_common/aws_common.dart';
import 'package:aws_signature_v4/aws_signature_v4.dart';

import '../config.dart';
import 'disk.dart';

final class S3Config {
  S3Config({
    required String endpoint,
    required this.bucket,
    required this.region,
    required this.accessKey,
    required this.secretKey,
    this.sessionToken,
    this.maxBytes = 8388608,
    this.caFile,
    this.maxConcurrent = 8,
    bool allowInsecureLoopback = false,
  }) : endpoint = Uri.parse(endpoint) {
    final u = this.endpoint;
    if (!u.hasAuthority ||
        u.host.isEmpty ||
        u.userInfo.isNotEmpty ||
        (u.path.isNotEmpty && u.path != '/') ||
        u.hasQuery ||
        u.hasFragment ||
        (u.scheme != 'https' &&
            !(allowInsecureLoopback &&
                u.scheme == 'http' &&
                ['127.0.0.1', '::1', 'localhost'].contains(u.host))) ||
        !RegExp(r'^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$').hasMatch(bucket) ||
        !RegExp(r'^[a-z0-9-]{1,32}$').hasMatch(region) ||
        accessKey.isEmpty ||
        secretKey.isEmpty ||
        maxBytes < 1 ||
        maxBytes > 67108864 ||
        maxConcurrent < 1 ||
        maxConcurrent > 32) {
      throw const FormatException('Invalid S3 configuration.');
    }
  }
  final Uri endpoint;
  final String bucket, region, accessKey, secretKey;
  final String? sessionToken, caFile;
  final int maxBytes, maxConcurrent;
  factory S3Config.fromEnvironment(Environment env, {bool local = false}) =>
      S3Config(
        endpoint: env.string('S3_ENDPOINT', fallback: ''),
        bucket: env.string('S3_BUCKET', fallback: ''),
        region: env.string('S3_REGION', fallback: 'us-east-1'),
        accessKey: env.string('S3_ACCESS_KEY', fallback: ''),
        secretKey: env.string('S3_SECRET_KEY', fallback: ''),
        sessionToken: env.get('S3_SESSION_TOKEN'),
        caFile: env.get('S3_SSL_CA'),
        maxBytes: env.integer('STORAGE_MAX_BYTES', fallback: 8388608),
        allowInsecureLoopback: local,
      );
}

/// Path-style S3 API, signed single-chunk bodies. Endpoint is trusted static
/// configuration; no redirects, public ACLs, arbitrary URLs or user endpoints.
final class S3Disk implements StorageDisk {
  S3Disk(this.config)
    : _signer = AWSSigV4Signer(
        credentialsProvider: AWSCredentialsProvider(
          AWSCredentials(
            config.accessKey,
            config.secretKey,
            config.sessionToken,
          ),
        ),
      );
  final S3Config config;
  final AWSSigV4Signer _signer;
  int _active = 0;
  Uri _uri(String key) => config.endpoint.replace(
    pathSegments: [config.bucket, ...StorageKey.parse(key)],
  );
  AWSCredentialScope get _scope =>
      AWSCredentialScope(region: config.region, service: AWSService.s3);

  Future<({int status, Uint8List bytes})> _request(
    AWSHttpMethod method,
    String key, [
    List<int>? body,
  ]) async {
    final uri = _uri(key);
    if (_active >= config.maxConcurrent) throw const StorageFailure();
    _active++;
    HttpClient? client;
    try {
      final context = config.caFile == null
          ? null
          : (SecurityContext(withTrustedRoots: true)
              ..setTrustedCertificates(config.caFile!));
      final transport = HttpClient(context: context)
        ..connectionTimeout = const Duration(seconds: 5)
        ..autoUncompress = false;
      client = transport;
      return await _exchange(
        transport,
        method,
        uri,
        body,
      ).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw const StorageFailure();
    } finally {
      client?.close(force: true);
      _active--;
    }
  }

  Future<({int status, Uint8List bytes})> _exchange(
    HttpClient client,
    AWSHttpMethod method,
    Uri uri,
    List<int>? body,
  ) async {
    {
      final signed = await _signer.sign(
        AWSHttpRequest(
          method: method,
          uri: uri,
          body: body,
          headers: {
            if (body != null) 'content-type': 'application/octet-stream',
          },
          followRedirects: false,
        ),
        credentialScope: _scope,
        serviceConfiguration: S3ServiceConfiguration(),
      );
      final request = await client
          .openUrl(method.value, uri)
          .timeout(const Duration(seconds: 10));
      request.followRedirects = false;
      signed.headers.forEach((k, v) => request.headers.set(k, v));
      request.contentLength = body?.length ?? 0;
      if (body != null) request.add(body);
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final builder = BytesBuilder(copy: false);
      if (method != AWSHttpMethod.head && response.statusCode == 200) {
        if (response.contentLength > config.maxBytes)
          throw const StorageFailure();
        await for (final chunk in response.timeout(
          const Duration(seconds: 10),
        )) {
          if (builder.length + chunk.length > config.maxBytes)
            throw const StorageFailure();
          builder.add(chunk);
        }
      }
      return (status: response.statusCode, bytes: builder.takeBytes());
    }
  }

  @override
  Future<void> put(String key, List<int> bytes) async {
    StorageKey.parse(key);
    if (bytes.length > config.maxBytes || bytes.any((b) => b < 0 || b > 255))
      throw ArgumentError('Invalid storage value.');
    final result = await _request(
      AWSHttpMethod.put,
      key,
      Uint8List.fromList(bytes),
    );
    if (result.status != 200) throw const StorageFailure();
  }

  @override
  Future<Uint8List?> get(String key) async {
    final result = await _request(AWSHttpMethod.get, key);
    if (result.status == 404) return null;
    if (result.status != 200) throw const StorageFailure();
    return result.bytes;
  }

  @override
  Future<bool> exists(String key) async {
    final result = await _request(AWSHttpMethod.head, key);
    if (result.status == 404) return false;
    if (result.status != 200) throw const StorageFailure();
    return true;
  }

  @override
  Future<bool> delete(String key) async {
    // S3 DELETE itself is idempotent; existence is a best-effort prior check,
    // not an atomic conditional delete.
    if (!await exists(key)) return false;
    final result = await _request(AWSHttpMethod.delete, key);
    if (result.status != 204 && result.status != 200)
      throw const StorageFailure();
    return true;
  }
}
