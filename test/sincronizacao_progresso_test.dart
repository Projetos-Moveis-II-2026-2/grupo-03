import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:projeto_com_api/controllers/progresso_controller.dart';
import 'package:projeto_com_api/models/progresso_estudo.dart';
import 'package:projeto_com_api/models/srs_interval.dart';
import 'package:projeto_com_api/repositories/flashcard_repository.dart';
import 'package:projeto_com_api/repositories/progresso_repository.dart';
import 'package:projeto_com_api/repositories/questao_repository.dart';
import 'package:projeto_com_api/services/conteudo_api.dart';
import 'package:projeto_com_api/services/sincronizacao_progresso.dart';

const _uid = '11111111-2222-3333-4444-555555555555';

/// Simula a tabela `progresso_srs_usuario` (PK usuario/tipo/item) sem rede.
class _FakeSupabase extends ConteudoApi {
  _FakeSupabase({this.logado = true})
    : super(
        url: 'https://projeto.supabase.co',
        publishableKey: 'chave-publica',
      );

  bool logado;
  bool offline = false;
  final Map<String, Map<String, dynamic>> tabela = {};
  int envios = 0;

  @override
  bool get temSessao => logado;

  @override
  Future<List<Map<String, dynamic>>> listar(String tabela) async => const [];

  @override
  Future<List<Map<String, dynamic>>> listarProgresso(
    String usuarioId, {
    String? tipoItem,
  }) async {
    if (offline) throw DioException(requestOptions: RequestOptions());
    return tabela.values
        .where((l) => l['usuario_id'] == usuarioId)
        .where((l) => tipoItem == null || l['tipo_item'] == tipoItem)
        .map(Map<String, dynamic>.from)
        .toList();
  }

  @override
  Future<void> salvarProgresso(List<Map<String, dynamic>> linhas) async {
    if (offline) throw DioException(requestOptions: RequestOptions());
    envios++;
    for (final l in linhas) {
      tabela['${l['usuario_id']}|${l['tipo_item']}|${l['item_id']}'] = l;
    }
  }

  Map<String, dynamic>? linha(String tipo, String item) =>
      tabela['$_uid|$tipo|$item'];
}

Future<void> _esperar() => Future<void>.delayed(Duration.zero);

void main() {
  group('ConteudoApi (progresso)', () {
    test('upsert usa on_conflict da PK, Prefer e JWT do usuário', () async {
      RequestOptions? req;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              req = o;
              h.resolve(Response<void>(requestOptions: o, statusCode: 201));
            },
          ),
        );
      final api = ConteudoApi(
        dio: dio,
        url: 'https://projeto.supabase.co/',
        publishableKey: 'chave-publica',
        accessTokenProvider: () => 'jwt-do-usuario',
      );

      await api.salvarProgresso([
        {'usuario_id': _uid, 'tipo_item': 'flashcard', 'item_id': 'c1'},
      ]);

      expect(req!.method, 'POST');
      expect(req!.uri.path, '/rest/v1/progresso_srs_usuario');
      expect(
        req!.uri.queryParameters['on_conflict'],
        'usuario_id,tipo_item,item_id',
      );
      expect(req!.headers['Prefer'], contains('resolution=merge-duplicates'));
      expect(req!.headers['Authorization'], 'Bearer jwt-do-usuario');
    });

    test('leitura filtra por usuário e tipo', () async {
      RequestOptions? req;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (o, h) {
              req = o;
              h.resolve(Response<List<dynamic>>(requestOptions: o, data: []));
            },
          ),
        );
      final api = ConteudoApi(
        dio: dio,
        url: 'https://projeto.supabase.co',
        publishableKey: 'chave-publica',
        accessTokenProvider: () => 'jwt',
      );

      await api.listarProgresso(_uid, tipoItem: 'questao');
      expect(req!.uri.queryParameters['usuario_id'], 'eq.$_uid');
      expect(req!.uri.queryParameters['tipo_item'], 'eq.questao');
    });

    test('sem sessão não envia nada ao banco', () async {
      final api = ConteudoApi(
        dio: Dio(),
        url: 'https://projeto.supabase.co',
        publishableKey: 'chave-publica',
        accessTokenProvider: () => null,
      );
      expect(api.temSessao, isFalse);
      expect(
        () => api.salvarProgresso([{'item_id': 'x'}]),
        throwsStateError,
      );
    });
  });

  group('Conversão de linhas', () {
    test('intervalo SRS sobrevive à ida e volta pelo banco', () {
      final original = SrsInterval(
        repetition: 2,
        easeFactor: 2.3,
        intervalDays: 6,
        nextReview: DateTime(2026, 12, 7),
        ultimaRevisao: DateTime(2026, 12, 1, 20, 30),
      );
      final linha = SincronizacaoProgresso.linhaDoIntervalo(
        _uid,
        'flashcard',
        'card_1',
        original,
      );
      final volta = SincronizacaoProgresso.intervaloDaLinha(linha);

      expect(volta.repetition, 2);
      expect(volta.easeFactor, 2.3);
      expect(volta.intervalDays, 6);
      expect(volta.nextReview, DateTime(2026, 12, 7));
      expect(volta.ultimaRevisao, DateTime(2026, 12, 1, 20, 30));
    });

    test('progresso geral usa tipo/item "geral" e guarda o JSON', () {
      final p = ProgressoEstudo(
        ofensivaAtual: 3,
        conquistas: ['first_step'],
        atualizadoEm: DateTime(2026, 12, 1),
      );
      final linha = SincronizacaoProgresso.linhaDoGeral(_uid, p);
      expect(linha['tipo_item'], 'geral');
      expect(linha['item_id'], 'geral');
      final volta = SincronizacaoProgresso.progressoDaLinha(linha);
      expect(volta.ofensivaAtual, 3);
      expect(volta.conquistas, ['first_step']);
      expect(volta.atualizadoEm, DateTime(2026, 12, 1));
    });
  });

  group('Mescla', () {
    test('vence a revisão mais recente de cada item', () {
      final antigo = DateTime(2026, 11, 1);
      final novo = DateTime(2026, 11, 20);
      final mescla = SincronizacaoProgresso.mesclarIntervalos(
        {
          'a': SrsInterval(repetition: 1, ultimaRevisao: antigo),
          'b': SrsInterval(repetition: 2, ultimaRevisao: novo),
          'nunca': SrsInterval(),
        },
        {
          'a': SrsInterval(repetition: 3, ultimaRevisao: novo),
          'b': SrsInterval(repetition: 0, ultimaRevisao: antigo),
          'so_remoto': SrsInterval(repetition: 1, ultimaRevisao: antigo),
        },
      );
      expect(mescla.aplicar.keys, unorderedEquals(['a', 'so_remoto']));
      expect(mescla.enviar.keys, ['b']);
    });

    test('progresso geral: mais novo vence, conquistas são unidas', () {
      final local = ProgressoEstudo(
        segundosEstudados: 60,
        maiorOfensiva: 5,
        conquistas: ['local'],
        atualizadoEm: DateTime(2026, 11, 1),
      );
      final remoto = ProgressoEstudo(
        segundosEstudados: 600,
        maiorOfensiva: 2,
        conquistas: ['remota'],
        atualizadoEm: DateTime(2026, 11, 2),
      );
      final m = SincronizacaoProgresso.mesclarGeral(local, remoto);
      expect(m.segundosEstudados, 600);
      expect(m.maiorOfensiva, 5);
      expect(m.conquistas, unorderedEquals(['local', 'remota']));
    });
  });

  group('FlashcardRepository sincronizado', () {
    test('salvar um intervalo envia a linha ao Supabase', () async {
      final api = _FakeSupabase();
      final repo = FlashcardRepository(api: api)..definirUsuario(_uid);
      await _esperar();

      repo.saveInterval(
        'card_1',
        SrsInterval().update(true, agora: DateTime.now()),
      );
      await _esperar();

      final linha = api.linha('flashcard', 'card_1')!;
      expect(linha['repetition'], 1);
    });

    test('ao entrar em outro aparelho, baixa o progresso remoto', () async {
      final api = _FakeSupabase();
      await api.salvarProgresso([
        SincronizacaoProgresso.linhaDoIntervalo(
          _uid,
          'flashcard',
          'card_1',
          SrsInterval(repetition: 3, ultimaRevisao: DateTime(2026, 11, 30)),
        ),
      ]);

      final repo = FlashcardRepository(api: api)..definirUsuario(_uid);
      await repo.sincronizar();

      expect(repo.getInterval('card_1').repetition, 3);
      expect(repo.contarDominados(), 1);
    });

    test('offline mantém o local e reenvia depois', () async {
      final api = _FakeSupabase()..offline = true;
      final repo = QuestaoRepository(api: api)..definirUsuario(_uid);
      await _esperar();

      repo.saveInterval('q_1', SrsInterval(ultimaRevisao: DateTime.now()));
      await _esperar();
      expect(api.tabela, isEmpty);
      expect(repo.getInterval('q_1').ultimaRevisao, isNotNull);

      api.offline = false;
      repo.saveInterval('q_2', SrsInterval(ultimaRevisao: DateTime.now()));
      await _esperar();
      expect(api.linha('questao', 'q_1'), isNotNull);
      expect(api.linha('questao', 'q_2'), isNotNull);
    });

    test('sem sessão Supabase não tenta sincronizar', () async {
      final api = _FakeSupabase(logado: false);
      final repo = FlashcardRepository(api: api)..definirUsuario(_uid);
      repo.saveInterval('card_1', SrsInterval(ultimaRevisao: DateTime.now()));
      await _esperar();
      expect(api.envios, 0);
    });
  });

  group('ProgressoController + ProgressoRepositorySupabase', () {
    test('baixa o progresso remoto mais novo ao logar', () async {
      final api = _FakeSupabase();
      await api.salvarProgresso([
        SincronizacaoProgresso.linhaDoGeral(
          _uid,
          ProgressoEstudo(
            ofensivaAtual: 4,
            ultimoDiaEstudo: DateTime.now(),
            conquistas: ['streak_starter'],
            atualizadoEm: DateTime.now(),
          ),
        ),
      ]);
      final controller = ProgressoController(
        ProgressoRepositorySupabase(local: ProgressoRepositoryLocal(), api: api),
      );

      await controller.carregarUsuario(_uid);

      expect(controller.ofensiva, 4);
      expect(controller.conquistas, ['streak_starter']);
    });

    test('primeira sincronização sobe o progresso do aparelho', () async {
      final api = _FakeSupabase();
      final local = ProgressoRepositoryLocal();
      await local.salvar(
        _uid,
        ProgressoEstudo(blocosConcluidos: 2, atualizadoEm: DateTime.now()),
      );
      final controller = ProgressoController(
        ProgressoRepositorySupabase(local: local, api: api),
      );

      await controller.carregarUsuario(_uid);

      final linha = api.linha('geral', 'geral')!;
      expect(linha['dados_progresso']['blocosConcluidos'], 2);
    });

    test('concluir um bloco envia a linha geral', () async {
      final api = _FakeSupabase();
      final controller = ProgressoController(
        ProgressoRepositorySupabase(local: ProgressoRepositoryLocal(), api: api),
      );
      await controller.carregarUsuario(_uid);

      controller.registrarBlocoConcluido(
        duracao: const Duration(minutes: 3),
        acertos: 4,
        total: 5,
      );
      await _esperar();
      await _esperar();

      final dados = api.linha('geral', 'geral')!['dados_progresso'] as Map;
      expect(dados['blocosConcluidos'], 1);
      expect(dados['segundosEstudados'], 180);
    });
  });
}
