import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/generation_controller.dart';
import 'package:edge_jevification/core/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/catalog_fixture.dart';

/// A escolha de modelo e os ajustes precisam sobreviver ao fechamento do app.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Simula fechar e abrir o app: o plugin relê o que está gravado.
  Future<SettingsStore> reopen() {
    SharedPreferences.resetStatic();
    return SettingsStore.load();
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('idioma persiste ao reabrir o app', () async {
    final store = await SettingsStore.load();
    expect(store.language, 'pt');
    store.saveLanguage('en');
    expect(store.language, 'en');
    await store.flush();
    expect((await reopen()).language, 'en');
    store.saveLanguage('es');
    await store.flush();
    expect((await reopen()).language, 'es');
  });

  test(
    'os ajustes de geração voltam iguais depois de fechar e abrir',
    () async {
      final store = await SettingsStore.load();
      const chosen = GenerationSettings(
        modelId: jevEditPack,
        resolution: 512,
        steps: 1,
        safetyEnabled: false,
      );
      store.saveGeneration(chosen);
      await store.flush();

      final restored = (await reopen()).generation;
      expect(restored.toJson(), chosen.toJson());
      expect(restored.modelId, jevEditPack);
      expect((restored.width, restored.height), (512, 512));
      expect(restored.safetyEnabled, isFalse);
    },
  );

  test(
    'uma leitura antes de o temporizador gravar já vê o valor novo',
    () async {
      final store = await SettingsStore.load();
      store.saveGeneration(const GenerationSettings(safetyEnabled: false));
      expect(store.generation.safetyEnabled, isFalse);
      await store.flush();
    },
  );

  test('a semente não vai para o disco', () {
    final json = const GenerationSettings(seed: 1234).toJson();
    expect(json.containsKey('seed'), isFalse);
    expect(GenerationSettings.fromJson(json).seed, isNull);
  });

  test(
    'campo inválido, fora da faixa ou desconhecido volta ao padrão sem derrubar a leitura',
    () async {
      SharedPreferences.setMockInitialValues({
        SettingsStore.generationKey:
            '{"modelId": 7, "resolution": 9000, "safetyEnabled": "sim", '
            '"campoDesconhecido": {"a": 1}}',
      });
      final settings = (await reopen()).generation;
      expect(settings.modelId, AiHost.defaultModelId);
      expect(settings.modelId, jevPack);
      expect(settings.resolution, 1024);
      expect(settings.safetyEnabled, isTrue);
    },
  );

  test('conteúdo que não é JSON cai nos ajustes padrão', () async {
    SharedPreferences.setMockInitialValues({
      SettingsStore.generationKey: 'isto não é json',
      SettingsStore.createKey: '[1, 2, 3]',
    });
    final store = await reopen();
    expect(store.generation.toJson(), const GenerationSettings().toJson());
    expect(store.create.lockedSeed, 42);
  });

  test('a escolha de modelo feita pela pessoa fica marcada', () async {
    final store = await SettingsStore.load();
    expect(store.modelChosenByUser, isFalse);
    store.markModelChosen();
    await Future<void>.delayed(Duration.zero);
    expect((await reopen()).modelChosenByUser, isTrue);
  });

  test(
    'a escolha com "Editar fotos" e as preferências do catálogo voltam depois de fechar e abrir',
    () async {
      final store = await SettingsStore.load();
      final withEdit = const ModelSelection(
        cardId: 'jeveration',
        recipeId: 'instant',
      ).withAddOn('vision', true);
      store.saveSelection(withEdit);
      store.saveCatalog(
        const CatalogPrefs()
            .copyWith(defaultCardId: () => 'jeveration')
            .touch('jeveration'),
      );
      await store.flush();

      final reopened = await reopen();
      expect(reopened.selection, withEdit);
      expect(reopened.catalog.defaultCardId, 'jeveration');
      expect(reopened.catalog.recents, ['jeveration']);
    },
  );

  test('preferências da tela Criar são guardadas', () async {
    final store = await SettingsStore.load();
    store.saveCreate(
      const CreatePrefs(
        assistantEnabled: true,
        webEnabled: true,
        seedLocked: true,
        lockedSeed: 955372734,
        style: 'Cinema',
        imageStrength: 0.8,
      ),
    );
    await store.flush();

    final prefs = (await reopen()).create;
    expect(prefs.assistantEnabled, isTrue);
    expect(prefs.webEnabled, isTrue);
    expect(prefs.seedLocked, isTrue);
    expect(prefs.lockedSeed, 955372734);
    expect(prefs.style, 'Cinema');
    expect(prefs.imageStrength, 0.8);
  });

  test('fontes da web não ficam ligadas sem o assistente', () {
    final prefs = CreatePrefs.fromJson(const {
      'assistantEnabled': false,
      'webEnabled': true,
    });
    expect(prefs.webEnabled, isFalse);
  });

  test('sem o plugin, a memória guarda durante a sessão', () {
    final store = SettingsStore.memory();
    const selection = ModelSelection(cardId: 'jeveration', recipeId: 'instant');
    store.saveGeneration(const GenerationSettings(safetyEnabled: false));
    store.saveSelection(selection);
    store.markModelChosen();
    expect(store.generation.safetyEnabled, isFalse);
    expect(store.selection, selection);
    expect(store.modelChosenByUser, isTrue);
  });

  test('o controlador grava a cada mudança de ajuste', () async {
    final store = await SettingsStore.load();
    final controller = GenerationController(store: store);
    addTearDown(controller.dispose);
    controller.update(
      controller.settings.copyWith(modelId: jevEditPack, safetyEnabled: false),
    );
    await store.flush();

    final restored = (await reopen()).generation;
    expect(restored.modelId, jevEditPack);
    expect(restored.safetyEnabled, isFalse);
  });
}
