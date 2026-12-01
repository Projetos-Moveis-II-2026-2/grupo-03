import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/progresso_estudo.dart';
import '../services/conteudo_api.dart';
import '../services/sincronizacao_progresso.dart';

/// Contrato de persistência do progresso do estudante.
///
/// [ProgressoRepositoryLocal] guarda só no aparelho; [ProgressoRepositorySupabase]
/// usa o aparelho como cache offline e sincroniza com o Supabase.
abstract class ProgressoRepository {
  /// Carrega o progresso do usuário. Retorna um progresso vazio se não houver.
  Future<ProgressoEstudo> carregar(String usuarioId);

  /// Grava o progresso do usuário.
  Future<void> salvar(String usuarioId, ProgressoEstudo progresso);

  /// Mescla [local] com a cópia remota. Retorna o progresso mesclado quando
  /// ele difere de [local], ou `null` se nada mudou ou não há cópia remota.
  Future<ProgressoEstudo?> sincronizar(
    String usuarioId,
    ProgressoEstudo local,
  );
}

/// Persistência local via SharedPreferences (uma chave por usuário).
///
/// Sem `prefs` (ex.: em testes), mantém os dados apenas em memória.
class ProgressoRepositoryLocal implements ProgressoRepository {
  static const String _prefixoChave = 'focodeck_progresso_';

  final SharedPreferences? _prefs;
  final Map<String, String> _memoria = {};

  ProgressoRepositoryLocal({SharedPreferences? prefs}) : _prefs = prefs;

  String _chave(String usuarioId) =>
      '$_prefixoChave${usuarioId.trim().toLowerCase()}';

  @override
  Future<ProgressoEstudo> carregar(String usuarioId) async {
    final chave = _chave(usuarioId);
    final raw = _prefs?.getString(chave) ?? _memoria[chave];
    if (raw == null || raw.isEmpty) return ProgressoEstudo();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return ProgressoEstudo.fromJson(decoded);
      }
    } catch (_) {
      // JSON inválido: recomeça com progresso vazio em vez de quebrar o app.
    }
    return ProgressoEstudo();
  }

  @override
  Future<void> salvar(String usuarioId, ProgressoEstudo progresso) async {
    final chave = _chave(usuarioId);
    final raw = jsonEncode(progresso.toJson());
    final prefs = _prefs;
    if (prefs != null) {
      await prefs.setString(chave, raw);
    } else {
      _memoria[chave] = raw;
    }
  }

  @override
  Future<ProgressoEstudo?> sincronizar(
    String usuarioId,
    ProgressoEstudo local,
  ) async => null;
}

/// Progresso salvo no aparelho e na linha `geral` de `progresso_srs_usuario`.
///
/// Leituras e gravações respondem pelo cache local (funciona offline); o
/// envio ao Supabase acontece em seguida e é repetido se falhar.
class ProgressoRepositorySupabase implements ProgressoRepository {
  final ProgressoRepository _local;
  final SincronizacaoProgresso _sync;

  ProgressoRepositorySupabase({
    required ProgressoRepository local,
    ConteudoApi? api,
  }) : _local = local,
       _sync = SincronizacaoProgresso(api ?? ConteudoApi());

  @override
  Future<ProgressoEstudo> carregar(String usuarioId) =>
      _local.carregar(usuarioId);

  @override
  Future<void> salvar(String usuarioId, ProgressoEstudo progresso) async {
    await _local.salvar(usuarioId, progresso);
    await _sync.enviarGeral(usuarioId, progresso);
  }

  @override
  Future<ProgressoEstudo?> sincronizar(
    String usuarioId,
    ProgressoEstudo local,
  ) async {
    final resultado = await _sync.baixarGeral(usuarioId);
    if (!resultado.sucesso) return null;
    final remoto = resultado.remoto;
    if (remoto == null) {
      // Primeira sincronização desta conta: sobe o que já existe no aparelho.
      if (local.atualizadoEm != null) await _sync.enviarGeral(usuarioId, local);
      return null;
    }
    final mesclado = SincronizacaoProgresso.mesclarGeral(local, remoto);
    final jsonMesclado = jsonEncode(mesclado.toJson());
    if (jsonMesclado != jsonEncode(remoto.toJson())) {
      await _sync.enviarGeral(usuarioId, mesclado);
    }
    if (jsonMesclado == jsonEncode(local.toJson())) return null;
    await _local.salvar(usuarioId, mesclado);
    return mesclado;
  }
}
