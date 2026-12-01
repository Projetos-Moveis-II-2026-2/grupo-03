import 'package:dio/dio.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Cliente PostgREST compartilhando configuração e sessão com o Supabase Auth.
class ConteudoApi {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  final Dio _dio;
  final String _url;
  final String _publishableKey;
  final String? Function()? _accessTokenProvider;

  ConteudoApi({
    Dio? dio,
    String? url,
    String? publishableKey,
    String? Function()? accessTokenProvider,
  })
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
              headers: {'Accept': 'application/json'},
            ),
          ),
      _url = url ?? supabaseUrl,
      _publishableKey = publishableKey ?? supabasePublishableKey,
      _accessTokenProvider = accessTokenProvider;

  SupabaseClient? get _activeClient {
    if (_url.isEmpty || _publishableKey.isEmpty) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  bool get configured => _url.isNotEmpty && _publishableKey.isNotEmpty;

  /// Tabela com o progresso SRS e as métricas gerais de cada usuário.
  static const tabelaProgresso = 'progresso_srs_usuario';

  String? get _accessToken =>
      _accessTokenProvider?.call() ??
      _activeClient?.auth.currentSession?.accessToken;

  /// Há um usuário autenticado (as políticas RLS do progresso exigem JWT).
  bool get temSessao => configured && _accessToken != null;

  String get _base => _url.replaceFirst(RegExp(r'/$'), '');

  Map<String, String> _headers(String? accessToken) => {
    'apikey': _publishableKey,
    'Authorization': 'Bearer ${accessToken ?? _publishableKey}',
    'Accept': 'application/json',
  };

  String _exigirSessao() {
    final token = configured ? _accessToken : null;
    if (token == null) {
      throw StateError('Sincronização exige um usuário autenticado.');
    }
    return token;
  }

  List<Map<String, dynamic>> _linhas(List<dynamic>? data) => (data ?? const [])
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList(growable: false);

  Future<List<Map<String, dynamic>>> listar(String tabela) async {
    if (!configured) {
      throw StateError(
        'A conexão com o serviço de conteúdo não está configurada.',
      );
    }
    final response = await _dio.get<List<dynamic>>(
      '$_base/rest/v1/$tabela',
      queryParameters: {'select': '*'},
      options: Options(headers: _headers(_accessToken)),
    );
    return _linhas(response.data);
  }

  /// Lê as linhas de progresso do usuário (opcionalmente de um tipo só).
  Future<List<Map<String, dynamic>>> listarProgresso(
    String usuarioId, {
    String? tipoItem,
  }) async {
    final token = _exigirSessao();
    final response = await _dio.get<List<dynamic>>(
      '$_base/rest/v1/$tabelaProgresso',
      queryParameters: {
        'select': '*',
        'usuario_id': 'eq.$usuarioId',
        if (tipoItem != null) 'tipo_item': 'eq.$tipoItem',
      },
      options: Options(headers: _headers(token)),
    );
    return _linhas(response.data);
  }

  /// Insere ou atualiza linhas de progresso pela chave primária
  /// (`usuario_id`, `tipo_item`, `item_id`).
  Future<void> salvarProgresso(List<Map<String, dynamic>> linhas) async {
    if (linhas.isEmpty) return;
    final token = _exigirSessao();
    await _dio.post<void>(
      '$_base/rest/v1/$tabelaProgresso',
      queryParameters: {'on_conflict': 'usuario_id,tipo_item,item_id'},
      data: linhas,
      options: Options(
        headers: {
          ..._headers(token),
          'Content-Type': 'application/json',
          'Prefer': 'resolution=merge-duplicates,return=minimal',
        },
      ),
    );
  }
}
