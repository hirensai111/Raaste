import 'package:dio/dio.dart';
import 'package:raaste/core/network/raaste_api.dart';

typedef Json = Map<String, dynamic>;

class ResearchException implements Exception {
  final String message;
  const ResearchException(this.message);
  @override
  String toString() => message;
}

class ResearchApi {
  final Dio _dio;
  bool localModel = false;
  bool localStorage = false;
  bool places = false;
  ResearchApi({Dio? dio}) : _dio = dio ?? RaasteApi.client();

  String get cacheScope => _dio.options.baseUrl;
  Future<dynamic> _request(
    String path, {
    Json? data,
    bool quick = false,
  }) async {
    try {
      final response = await _dio.request<dynamic>(
        '/research/$path',
        data: data,
        options: Options(
          method: data == null ? 'GET' : 'POST',
          receiveTimeout: Duration(seconds: quick ? 5 : 65),
        ),
      );
      return response.data;
    } on DioException catch (e) {
      final body = e.response?.data;
      final detail = body is Map ? body['detail'] : null;
      throw ResearchException(
        detail is String
            ? detail
            : switch (e.response?.statusCode) {
              401 || 403 => 'Please sign in with an authorised account.',
              422 => 'Check the fields and try again.',
              _ => 'Could not reach Raaste. Check your connection and retry.',
            },
      );
    }
  }

  Future<bool> isEditor() async {
    final result = await _request('me', quick: true);
    localModel = result['provider'] == 'ollama';
    localStorage = result['storage'] == 'local';
    places = result['places'] == true;
    return result['editor'] == true;
  }

  Future<List<Json>> catalog() async =>
      (await _request('catalog', quick: true) as List).cast<Json>();
  Future<Json> guide(String slug) async =>
      await _request('catalog/${Uri.encodeComponent(slug)}', quick: true)
          as Json;
  Future<List<Json>> runs() async =>
      (await _request('runs') as List).cast<Json>();
  Future<Json> start(String destination, String languages) async =>
      await _request(
            'runs',
            data: {'destination': destination, 'languages': languages},
          )
          as Json;
  Future<Json> run(String id) async => await _request('runs/$id') as Json;
  Future<Json> action(Json run, String action, [Json? fields]) async =>
      await _request(
            'runs/${run['id']}/$action',
            data: {'version': run['version'], ...?fields},
          )
          as Json;

  Future<Json> reports() async => await _request('reports') as Json;
  Future<void> moderate(Json report, String decision) async {
    await _request(
      'reports/${report['id']}',
      data: {'version': report['version'], 'decision': decision},
    );
  }

  Future<void> sendReport(
    String tripId,
    String subject,
    String topic,
    String answer,
  ) async {
    await _request(
      'reports',
      data: {
        'trip_id': tripId,
        'subject': subject,
        'topic': topic,
        'answer': answer,
      },
    );
  }
}
