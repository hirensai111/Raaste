import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

class RaasteApi {
  RaasteApi._();

  static String get origin {
    const buildUrl = String.fromEnvironment('RAASTE_API_URL');
    final configured =
        buildUrl.isEmpty ? dotenv.env['RAASTE_API_URL'] ?? '' : buildUrl;
    final url =
        configured.isEmpty && kDebugMode ? 'http://127.0.0.1:8000' : configured;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        (uri.scheme != 'https' &&
            !(kDebugMode &&
                uri.scheme == 'http' &&
                const [
                  '127.0.0.1',
                  'localhost',
                  '10.0.2.2',
                ].contains(uri.host)))) {
      return '';
    }
    return url.replaceFirst(RegExp(r'/+$'), '');
  }

  static Dio client() {
    final base = origin;
    final dio = Dio(
      BaseOptions(
        baseUrl:
            base.isEmpty
                ? 'https://unconfigured.invalid/api/v1'
                : '$base/api/v1',
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 270),
        followRedirects: false,
        contentType: Headers.jsonContentType,
      ),
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (base.isEmpty ||
              !options.uri.toString().startsWith('$base/api/v1/')) {
            return handler.reject(
              DioException(
                requestOptions: options,
                message: 'Configure RAASTE_API_URL.',
              ),
            );
          }
          if (!options.path.startsWith('/research/catalog')) {
            final token =
                Supabase.instance.client.auth.currentSession?.accessToken;
            if (token == null) {
              return handler.reject(
                DioException(
                  requestOptions: options,
                  message: 'Sign in to continue.',
                ),
              );
            }
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
      ),
    );
    return dio;
  }
}
