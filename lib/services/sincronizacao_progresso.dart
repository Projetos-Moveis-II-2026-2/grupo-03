import 'dart:math';

import '../models/progresso_estudo.dart';
import '../models/srs_interval.dart';
import 'conteudo_api.dart';

/// Resultado da mescla entre os intervalos SRS locais e os remotos.
class MesclaIntervalos {
  /// Itens em que a versão remota é mais recente: aplicar no aparelho.
  final Map<String, SrsInterval> aplicar;

  /// Itens em que a versão local é mais recente: enviar ao Supabase.
  final Map<String, SrsInterval> enviar;

  const MesclaIntervalos(this.aplicar, this.enviar);
}

/// Sincroniza o progresso do estudante com a tabela `progresso_srs_usuario`.
///
/// Esquema (PK `usuario_id, tipo_item, item_id`, RLS por `auth.uid()`):
/// - `tipo_item = 'flashcard' | 'questao'`: um intervalo SRS por item;
/// - `tipo_item = 'geral'`, `item_id = 'geral'`: o [ProgressoEstudo]
///   completo em `dados_progresso` (ofensiva, minutos, conquistas...).
///
/// O aparelho continua sendo a fonte imediata (offline primeiro). Em cada
/// conflito vence a versão estudada por último. Falhas de rede, sessão ou
/// permissão nunca apagam dados locais: o envio fica pendente e é repetido
/// no próximo envio ou na próxima sincronização completa.
class SincronizacaoProgresso {
  static const tipoFlashcard = 'flashcard';
  static const tipoQuestao = 'questao';
  static const tipoGeral = 'geral';

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _inicio = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  final ConteudoApi _api;

  /// Linhas cujo envio falhou, por `usuario|tipo|item` (a mais nova vence).
  final Map<String, Map<String, dynamic>> _pendentes = {};

  SincronizacaoProgresso(this._api);

  int get quantidadePendente => _pendentes.length;

  /// Só sincroniza com usuário autenticado no Supabase (UUID + JWT).
  bool podeSincronizar(String usuarioId) =>
      _uuid.hasMatch(usuarioId) && _api.temSessao;

  // ---------------------------------------------------------------------------
  // Intervalos SRS (flashcards e questões)
  // ---------------------------------------------------------------------------

  /// Baixa os intervalos remotos. Retorna `null` se não foi possível.
  Future<Map<String, SrsInterval>?> baixarIntervalos(
    String usuarioId,
    String tipoItem,
  ) async {
    if (!podeSincronizar(usuarioId)) return null;
    try {
      final linhas = await _api.listarProgresso(usuarioId, tipoItem: tipoItem);
      return {
        for (final linha in linhas)
          if ((linha['item_id']?.toString() ?? '').isNotEmpty)
            linha['item_id'].toString(): intervaloDaLinha(linha),
      };
    } catch (_) {
      return null;
    }
  }

  Future<bool> enviarIntervalos(
    String usuarioId,
    String tipoItem,
    Map<String, SrsInterval> intervalos,
  ) => _enviar(usuarioId, [
    for (final e in intervalos.entries)
      linhaDoIntervalo(usuarioId, tipoItem, e.key, e.value),
  ]);

  /// Compara item a item pela data da última revisão.
  static MesclaIntervalos mesclarIntervalos(
    Map<String, SrsInterval> local,
    Map<String, SrsInterval> remoto,
  ) {
    final aplicar = <String, SrsInterval>{};
    final enviar = <String, SrsInterval>{};
    remoto.forEach((id, r) {
      if (_carimbo(r).isAfter(_carimbo(local[id]))) aplicar[id] = r;
    });
    local.forEach((id, l) {
      // Itens nunca estudados não precisam existir no banco.
      if (l.ultimaRevisao == null) return;
      if (_carimbo(l).isAfter(_carimbo(remoto[id]))) enviar[id] = l;
    });
    return MesclaIntervalos(aplicar, enviar);
  }

  static DateTime _carimbo(SrsInterval? i) => i?.ultimaRevisao ?? _inicio;

  static Map<String, dynamic> linhaDoIntervalo(
    String usuarioId,
    String tipoItem,
    String itemId,
    SrsInterval i,
  ) => {
    'usuario_id': usuarioId,
    'tipo_item': tipoItem,
    'item_id': itemId,
    'repetition': i.repetition,
    'ease_factor': i.easeFactor,
    'interval_days': i.intervalDays,
    'next_review': i.nextReview.toUtc().toIso8601String(),
    'dados_progresso': {
      'ultimaRevisao': i.ultimaRevisao?.toUtc().toIso8601String(),
    },
    'updated_at': (i.ultimaRevisao ?? DateTime.now()).toUtc().toIso8601String(),
  };

  static SrsInterval intervaloDaLinha(Map<String, dynamic> linha) {
    final dados = linha['dados_progresso'];
    final revisao = dados is Map ? _data(dados['ultimaRevisao']) : null;
    return SrsInterval(
      repetition: (linha['repetition'] as num?)?.toInt() ?? 0,
      easeFactor: (linha['ease_factor'] as num?)?.toDouble() ?? 2.5,
      intervalDays: (linha['interval_days'] as num?)?.toInt() ?? 1,
      nextReview: _data(linha['next_review']),
      // Linhas criadas fora do app podem não ter `ultimaRevisao`.
      ultimaRevisao: revisao ?? _data(linha['updated_at']),
    );
  }

  // ---------------------------------------------------------------------------
  // Progresso geral (linha 'geral')
  // ---------------------------------------------------------------------------

  /// Baixa o progresso geral. `sucesso = false` indica falha (sem rede,
  /// sem sessão...); `remoto = null` com sucesso indica que ainda não há linha.
  Future<({bool sucesso, ProgressoEstudo? remoto})> baixarGeral(
    String usuarioId,
  ) async {
    if (!podeSincronizar(usuarioId)) return (sucesso: false, remoto: null);
    try {
      final linhas = await _api.listarProgresso(
        usuarioId,
        tipoItem: tipoGeral,
      );
      final linha = linhas.where((l) => l['item_id'] == tipoGeral).firstOrNull;
      return (
        sucesso: true,
        remoto: linha == null ? null : progressoDaLinha(linha),
      );
    } catch (_) {
      return (sucesso: false, remoto: null);
    }
  }

  Future<bool> enviarGeral(String usuarioId, ProgressoEstudo progresso) =>
      _enviar(usuarioId, [linhaDoGeral(usuarioId, progresso)]);

  /// Vence a versão atualizada por último. Conquistas e expressões nunca
  /// se perdem (são unidas), e a maior ofensiva é o máximo das duas.
  static ProgressoEstudo mesclarGeral(
    ProgressoEstudo local,
    ProgressoEstudo remoto,
  ) {
    final remotoMaisNovo = (remoto.atualizadoEm ?? _inicio).isAfter(
      local.atualizadoEm ?? _inicio,
    );
    final base = ProgressoEstudo.fromJson(
      (remotoMaisNovo ? remoto : local).toJson(),
    );
    final outro = remotoMaisNovo ? local : remoto;
    for (final c in outro.conquistas) {
      if (!base.conquistas.contains(c)) base.conquistas.add(c);
    }
    for (final e in outro.expressoesAprendidas) {
      if (!base.expressoesAprendidas.contains(e)) {
        base.expressoesAprendidas.add(e);
      }
    }
    base.maiorOfensiva = max(base.maiorOfensiva, outro.maiorOfensiva);
    return base;
  }

  static Map<String, dynamic> linhaDoGeral(
    String usuarioId,
    ProgressoEstudo p,
  ) => {
    'usuario_id': usuarioId,
    'tipo_item': tipoGeral,
    'item_id': tipoGeral,
    'repetition': 0,
    'ease_factor': 2.5,
    'interval_days': 1,
    'next_review': (p.atualizadoEm ?? DateTime.now()).toUtc().toIso8601String(),
    'dados_progresso': p.toJson(),
    'updated_at': (p.atualizadoEm ?? DateTime.now()).toUtc().toIso8601String(),
  };

  static ProgressoEstudo progressoDaLinha(Map<String, dynamic> linha) {
    final dados = linha['dados_progresso'];
    final progresso = ProgressoEstudo.fromJson(
      dados is Map ? Map<String, dynamic>.from(dados) : const {},
    );
    progresso.atualizadoEm ??= _data(linha['updated_at']);
    return progresso;
  }

  // ---------------------------------------------------------------------------

  static DateTime? _data(Object? valor) =>
      valor is String ? DateTime.tryParse(valor)?.toLocal() : null;

  /// Envia as linhas junto com as pendentes do mesmo usuário.
  Future<bool> _enviar(
    String usuarioId,
    List<Map<String, dynamic>> linhas,
  ) async {
    if (!podeSincronizar(usuarioId)) return false;
    for (final l in linhas) {
      _pendentes['${l['usuario_id']}|${l['tipo_item']}|${l['item_id']}'] = l;
    }
    final lote = _pendentes.entries
        .where((e) => e.value['usuario_id'] == usuarioId)
        .toList();
    if (lote.isEmpty) return true;
    try {
      await _api.salvarProgresso([for (final e in lote) e.value]);
      for (final e in lote) {
        // Mantém a linha se ela foi substituída por uma mais nova no meio.
        if (identical(_pendentes[e.key], e.value)) _pendentes.remove(e.key);
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
