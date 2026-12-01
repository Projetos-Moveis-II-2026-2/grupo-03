import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/card_ingles.dart';
import '../models/srs_interval.dart';
import '../services/conteudo_api.dart';
import '../services/gerador_conteudo_service.dart';
import '../services/sincronizacao_progresso.dart';

/// Repositório REST dos flashcards e persistência local dos intervalos SRS.
class FlashcardRepository extends ChangeNotifier {
  static const String _prefsKey = 'srs_flashcards_intervals';

  final SharedPreferences? _prefs;

  // Inicialize com todos os cartões disponíveis
  final ConteudoApi _api;
  // Conteúdo embarcado é apenas fallback offline; o primeiro carregamento
  // sempre consulta a API REST.
  final List<CardIngles> _cards = List.from(CardIngles.cardsIniciais);
  Future<List<CardIngles>>? _carregamento;
  bool _carregado = true;
  bool _remotoCarregado = false;

  // Mapeamento id -> SrsInterval para cada cartão.
  final Map<String, SrsInterval> _intervals = {};

  /// Cartões gerados automaticamente (Datamuse + dicionário + tradução).
  /// Ficam separados do conteúdo da API para não serem apagados quando
  /// `carregar()` substitui a lista remota, e persistem no aparelho.
  static const String _prefsGeradosKey = 'focodeck_cards_gerados';
  final List<CardIngles> _gerados = [];
  String _usuarioId = '';
  late final SincronizacaoProgresso _sync;

  String get _chaveIntervalos =>
      _usuarioId.isEmpty ? _prefsKey : '${_prefsKey}_$_usuarioId';
  String get _chaveGerados =>
      _usuarioId.isEmpty ? _prefsGeradosKey : '${_prefsGeradosKey}_$_usuarioId';

  FlashcardRepository({SharedPreferences? prefs, ConteudoApi? api})
    : _prefs = prefs,
      _api = api ?? ConteudoApi() {
    _sync = SincronizacaoProgresso(_api);
    // Inicializa o intervalo padrão para cada cartão
    for (var card in _cards) {
      _intervals[card.id] = SrsInterval();
    }
    _carregarDoPrefs();
    _carregarGeradosDoPrefs();
  }

  /// Define o usuário ativo para isolar intervalos SRS e cartões gerados.
  void definirUsuario(String usuarioId) {
    final id = usuarioId.trim().toLowerCase();
    if (id == _usuarioId) return;
    _usuarioId = id;
    _gerados.clear();
    _intervals.clear();
    for (final card in _cards) {
      _intervals[card.id] = SrsInterval();
    }
    _carregarDoPrefs();
    _carregarGeradosDoPrefs();
    notifyListeners();
    sincronizar();
  }

  void _carregarGeradosDoPrefs() {
    final raw = _prefs?.getString(_chaveGerados);
    if (raw == null || raw.isEmpty) return;
    try {
      final lista = jsonDecode(raw);
      if (lista is! List) return;
      for (final item in lista.whereType<Map>()) {
        final json = Map<String, dynamic>.from(item);
        // Decks salvos por versões antigas traziam o emoji no título.
        json['categoria'] = json['categoria']
            ?.toString()
            .replaceAll('✨', '')
            .trim();
        final card = CardIngles.fromJson(json);
        if (card.id.isEmpty) continue;
        _gerados.add(card);
        _intervals.putIfAbsent(card.id, SrsInterval.new);
      }
    } catch (_) {}
  }

  /// Cartões gerados automaticamente, na ordem em que foram criados.
  List<CardIngles> get cardsGerados => List.unmodifiable(_gerados);

  /// Adiciona cartões gerados, substituindo o deck anterior do mesmo tema.
  void adicionarGerados(List<CardIngles> novos) {
    final temas = novos
        .map((c) => GeradorConteudoService.prefixoDoTema(c.id))
        .toSet();
    _gerados
      ..removeWhere(
        (c) => temas.contains(GeradorConteudoService.prefixoDoTema(c.id)),
      )
      ..addAll(novos);
    for (final card in novos) {
      _intervals.putIfAbsent(card.id, SrsInterval.new);
    }
    _prefs?.setString(
      _chaveGerados,
      jsonEncode(_gerados.map((c) => c.toJson()).toList()),
    );
    notifyListeners();
  }

  bool get hasCachedCards => _carregado && _cards.isNotEmpty;
  bool get hasRemoteData => _remotoCarregado;

  /// Busca conteúdo da tabela documentada `cards_vocabulario`, mantendo o
  /// último resultado em memória para navegação e uso durante a sessão.
  Future<List<CardIngles>> carregar({bool atualizar = false}) {
    if (_carregamento != null) return _carregamento!;
    if (!atualizar && _remotoCarregado) return Future.value(getAll());
    final request = _api.listar('cards_vocabulario').then((rows) {
      final cards = rows
          .map(CardIngles.fromJson)
          .where((c) => c.id.isNotEmpty)
          .toList();
      // Não substitui um cache válido por uma resposta vazia. O chamador pode
      // continuar a sessão e oferecer nova tentativa de atualização.
      if (cards.isEmpty) {
        throw StateError('A API não retornou flashcards.');
      }
      _cards
        ..clear()
        ..addAll(cards);
      for (final card in cards) {
        _intervals.putIfAbsent(card.id, SrsInterval.new);
      }
      _carregado = true;
      _remotoCarregado = true;
      notifyListeners();
      return getAll();
    });
    _carregamento = request;
    return request.whenComplete(() => _carregamento = null);
  }

  /// Mescla os intervalos com `progresso_srs_usuario` (vence a revisão
  /// mais recente) e envia ao Supabase o que só existe no aparelho.
  Future<void> sincronizar() async {
    final usuario = _usuarioId;
    final remoto = await _sync.baixarIntervalos(
      usuario,
      SincronizacaoProgresso.tipoFlashcard,
    );
    if (remoto == null || usuario != _usuarioId) return;
    final mescla = SincronizacaoProgresso.mesclarIntervalos(_intervals, remoto);
    if (mescla.aplicar.isNotEmpty) {
      _intervals.addAll(mescla.aplicar);
      _salvarNoPrefs();
      notifyListeners();
    }
    if (mescla.enviar.isNotEmpty) {
      await _sync.enviarIntervalos(
        usuario,
        SincronizacaoProgresso.tipoFlashcard,
        mescla.enviar,
      );
    }
  }

  void _carregarDoPrefs() {
    if (_prefs == null) return;
    final jsonStr = _prefs.getString(_chaveIntervalos);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final Map<String, dynamic> data = jsonDecode(jsonStr);
        data.forEach((key, value) {
          if (value is Map) {
            _intervals[key] = SrsInterval.fromMap(
              Map<String, dynamic>.from(value),
            );
          }
        });
      } catch (_) {}
    }
  }

  void _salvarNoPrefs() {
    if (_prefs == null) return;
    final jsonStr = jsonEncode(
      _intervals.map((k, v) => MapEntry(k, v.toMap())),
    );
    _prefs.setString(_chaveIntervalos, jsonStr);
  }

  /// Retorna todos os flashcards (conteúdo da API + gerados).
  List<CardIngles> getAll() {
    final ids = _cards.map((c) => c.id).toSet();
    return List.unmodifiable([
      ..._cards,
      ..._gerados.where((c) => !ids.contains(c.id)),
    ]);
  }

  /// Obtém o intervalo SRS associado a um cartão.
  SrsInterval getInterval(String cardId) => _intervals[cardId] ?? SrsInterval();

  /// Estado da palavra: fonte única para Home, Perfil, conquistas e resumo.
  EstadoPalavra estadoDaPalavra(String cardId) => getInterval(cardId).estado;

  /// Persiste (ou atualiza) o intervalo de um cartão.
  void saveInterval(String cardId, SrsInterval intervalo) {
    _intervals[cardId] = intervalo;
    _salvarNoPrefs();
    notifyListeners();
    _sync.enviarIntervalos(_usuarioId, SincronizacaoProgresso.tipoFlashcard, {
      cardId: intervalo,
    });
  }

  /// Quantidade de cartões com revisão vencida (disponíveis agora).
  ///
  /// Considera apenas os cartões do conteúdo atual (`_cards`): intervalos
  /// antigos de cartões que não vieram da API não entram na contagem.
  int contarPendentes() {
    final now = DateTime.now();
    return getAll()
        .where((c) => !getInterval(c.id).nextReview.isAfter(now))
        .length;
  }

  /// Quantidade de palavras dominadas pelo estudante (apenas do conteúdo atual).
  int contarDominados() => getAll()
      .where((c) => estadoDaPalavra(c.id) == EstadoPalavra.dominada)
      .length;

  /// Busca um bloco de flashcards para a próxima sessão de revisão.
  /// Prioriza cartões cujo próximo review já passou e limita ao tamanho do bloco.
  List<CardIngles> getDueCardsBlock(
    int limit, {
    List<CardIngles>? cardsFiltro,
  }) {
    final now = DateTime.now();

    final List<CardIngles> sourceList;
    if (cardsFiltro != null && cardsFiltro.isNotEmpty) {
      for (final card in cardsFiltro) {
        _intervals.putIfAbsent(card.id, () => SrsInterval());
      }
      sourceList = cardsFiltro.toList();
    } else {
      sourceList = getAll().toList();
    }

    sourceList.sort((a, b) {
      final intA = getInterval(a.id);
      final intB = getInterval(b.id);

      return SrsInterval.compararPrioridade(intA, intB, now);
    });

    return sourceList.take(limit).toList();
  }
}
