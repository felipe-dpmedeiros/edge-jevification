import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/catalog/capabilities.dart';
import 'package:edge_jevification/core/catalog/catalog_controller.dart';
import 'package:edge_jevification/core/catalog/model_card.dart';
import 'package:edge_jevification/core/formatting.dart';
import 'package:edge_jevification/core/generation_controller.dart';
import 'package:edge_jevification/core/perf/perf_store.dart';
import 'package:edge_jevification/core/settings_store.dart';

import 'support/catalog_fixture.dart';

/// O catálogo v2 do lado do Flutter, com o único cartão do app: o Jeveration.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(
    'io.github.felipedpmedeiros.edgejevification/ai_host',
  );

  late Map<Object?, Object?> catalog;
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    catalog = catalogFixture();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'imageCatalogV2':
              return catalog;
            case 'imageEngineStatus':
              final id = (call.arguments as Map?)?['modelId'];
              return {'modelId': id, 'modelName': '$id'};
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  CatalogSnapshot snapshotOf(Map<Object?, Object?> map) =>
      CatalogSnapshot.fromMap(map);

  const plain = ModelSelection(cardId: 'jeveration', recipeId: 'instant');
  final withEdit = plain.withAddOn('vision', true);

  group('cartão e capacidades', () {
    test(
      'o catálogo chega com um cartão de uma passada, o complemento de fotos e os apelidos',
      () {
        final snapshot = snapshotOf(catalogFixture());
        expect(snapshot.cards.map((card) => card.id), ['jeveration']);
        final card = snapshot.card('jeveration')!;
        expect(card.isOnePass, isTrue);
        expect(card.sizes, [512]);
        expect(card.defaultResolution, 512);
        expect(card.capabilities, {Capability.textToImage});
        // Uma passada: a receita é travada, sem passos para mexer.
        expect(card.recipes.map((recipe) => recipe.id), ['instant']);
        final recipe = card.recipe('instant')!;
        expect(recipe.locked, isTrue);
        expect((recipe.steps, recipe.maxSteps), (1, 1));
        expect(card.defaultSelection, plain);
        final vision = card.addOn('vision')!;
        expect(vision.label, 'Editar fotos');
        expect(vision.unlocks, {Capability.referenceEdit});
        expect(vision.bytes, jevAddOnBytes);
        expect(card.variants.map((variant) => variant.packId), [
          jevPack,
          jevEditPack,
        ]);
        expect(card.variantFor(withEdit)!.capabilities, {
          Capability.textToImage,
          Capability.referenceEdit,
        });
        expect(snapshot.aliases[jevPack], plain);
        expect(snapshot.aliases[jevEditPack], withEdit);
        expect(snapshot.findPack(jevEditPack)!.$1.id, 'jeveration');
      },
    );

    test(
      'Jeveration instalado: usar foto pede só "Editar fotos", depois fica pronta',
      () {
        final before = Capabilities.stateOf(
          snapshotOf(catalogFixture(installed: {jevPack})),
          plain,
          Capability.referenceEdit,
        );
        expect(before.readiness, Readiness.needsDownload);
        expect(before.addOn!.label, 'Editar fotos');
        expect(before.bytes, jevVisionBytes + jevSourceBytes);
        expect(
          before.downloadLabel('usar foto'),
          'Baixar 385 MB para usar foto',
        );
        // O mesmo cartão e a mesma receita, só com o complemento ligado.
        expect(before.target, withEdit);

        // Sem nada no aparelho, falta o pacote inteiro com edição.
        expect(
          Capabilities.stateOf(
            snapshotOf(catalogFixture()),
            plain,
            Capability.referenceEdit,
          ).bytes,
          jevEditBytes,
        );

        final after = Capabilities.stateOf(
          snapshotOf(catalogFixture(installed: {jevEditPack})),
          plain,
          Capability.referenceEdit,
        );
        expect(after.ready, isTrue);
        expect(after.needsToggle, isTrue);
        final on = Capabilities.stateOf(
          snapshotOf(catalogFixture(installed: {jevEditPack})),
          withEdit,
          Capability.referenceEdit,
        );
        expect(on.ready, isTrue);
        expect(on.needsToggle, isFalse);
      },
    );

    test(
      'foto como base e várias fotos: não há como, nem outro modelo para sugerir',
      () {
        final snapshot = snapshotOf(catalogFixture(installed: {jevEditPack}));
        final base = Capabilities.stateOf(
          snapshot,
          withEdit,
          Capability.img2img,
        );
        expect(base.readiness, Readiness.unavailable);
        expect(base.reason, 'Jeveration (instantâneo) não parte de uma foto.');
        expect(base.alternative, isNull);
        final many = Capabilities.stateOf(
          snapshot,
          withEdit,
          Capability.multiReference,
        );
        expect(many.readiness, Readiness.unavailable);
        expect(many.alternative, isNull);
      },
    );
  });

  group('CatalogController', () {
    Future<(CatalogController, GenerationController)> boot({
      GenerationSettings settings = const GenerationSettings(),
      SettingsStore? store,
    }) async {
      final memory = store ?? SettingsStore.memory();
      final generation = GenerationController(
        settings: settings,
        store: memory,
      );
      final controller = CatalogController(
        store: memory,
        generation: generation,
      );
      addTearDown(controller.dispose);
      addTearDown(generation.dispose);
      await controller.refresh();
      return (controller, generation);
    }

    test(
      'quem salvou o id do pacote com edição chega no Jeveration com "Editar fotos"',
      () async {
        catalog = catalogFixture(installed: {jevEditPack});
        final store = SettingsStore.memory()..markModelChosen();
        final (controller, generation) = await boot(
          settings: const GenerationSettings(
            modelId: jevEditPack,
            resolution: 256,
          ),
          store: store,
        );
        expect(controller.selection, withEdit);
        expect(generation.settings.modelId, jevEditPack);
        // O Jeveration só pinta 512 px: um tamanho antigo não sobrevive.
        expect(generation.settings.resolution, 512);
        // A migração é gravada: na próxima abertura a escolha já está no formato v2.
        expect(store.selection, controller.selection);
      },
    );

    test(
      'a escolha da pessoa vale sem o download: o complemento que falta não some sozinho',
      () async {
        catalog = catalogFixture(installed: {jevPack});
        final store = SettingsStore.memory()..saveSelection(withEdit);
        final (controller, generation) = await boot(store: store);
        expect(controller.selection, withEdit);
        expect(controller.selectedVariant!.installed, isFalse);
        expect(controller.selectedVariant!.missingBytes, jevAddOnBytes);
        expect(generation.settings.modelId, jevEditPack);
      },
    );

    test(
      'sem escolha, abre o Jeveration instalado: 512 × 512, uma passada',
      () async {
        catalog = catalogFixture(installed: {jevPack});
        final (controller, generation) = await boot();
        expect(controller.selection, plain);
        expect(controller.installedCards.map((card) => card.id), [
          'jeveration',
        ]);
        final settings = generation.settings;
        expect(settings.modelId, jevPack);
        expect((settings.width, settings.height), (512, 512));
        expect(settings.steps, 1);
        expect(controller.estimate()!.label, '~12 s · estimativa');
        expect(controller.estimate(photo: true)!.seconds, greaterThan(12));
      },
    );

    test('nada instalado: sugere o Jeveration para começar', () async {
      final (controller, generation) = await boot();
      expect(controller.suggestedCard!.id, 'jeveration');
      expect(controller.selection, plain);
      expect(controller.installedCards, isEmpty);
      expect(controller.downloadableCards.map((card) => card.id), [
        'jeveration',
      ]);
      expect(controller.selectedVariant!.missingBytes, jevBaseBytes);
      expect(formatBytes(jevBaseBytes), '4,28 GB');
      expect(generation.settings.modelId, jevPack);
    });

    test('ligar "Editar fotos" troca o pacote sem trocar de cartão', () async {
      catalog = catalogFixture(installed: {jevEditPack});
      final store = SettingsStore.memory();
      final (controller, generation) = await boot(store: store);
      controller.setAddOn('vision', true);
      expect(controller.selection, withEdit);
      expect(generation.settings.modelId, jevEditPack);
      expect(store.selection, withEdit);
      controller.setAddOn('vision', false);
      expect(controller.selection, plain);
      expect(generation.settings.modelId, jevPack);
    });

    test('download concluído aparece como aviso e para a consulta', () async {
      catalog = catalogFixture(installed: {jevPack}, downloading: jevEditPack);
      final (controller, _) = await boot();
      expect(controller.downloading, isTrue);
      expect(
        controller.snapshot
            .card('jeveration')!
            .variantFor(withEdit)!
            .installing,
        isTrue,
      );
      catalog = catalogFixture(installed: {jevEditPack});
      await controller.refresh();
      expect(controller.downloading, isFalse);
      expect(controller.lastInstalledPackId, jevEditPack);
    });
  });

  group('tempo estimado', () {
    test('a referência do cartão: 12 s a 512 px; a primeira edição de uma foto, 36 s', () {
      final recipe = snapshotOf(
        catalogFixture(),
      ).card('jeveration')!.recipe('instant')!;
      expect(
        PerfStore.referenceSeconds(
          recipe: recipe,
          width: 512,
          height: 512,
          steps: 1,
        ),
        12,
      );
      expect(
        PerfStore.referenceSeconds(
          recipe: recipe,
          width: 512,
          height: 512,
          steps: 1,
          photo: true,
        ),
        36,
      );
    });

    test('medição deste aparelho vence a referência e usa a mediana', () {
      final card = snapshotOf(
        catalogFixture(installed: {jevPack}),
      ).card('jeveration')!;
      final recipe = card.recipe('instant')!;
      final perf = PerfStore.memory();
      PerfEstimate? estimate({bool photo = false}) => perf.estimate(
        card: card,
        recipe: recipe,
        width: 512,
        height: 512,
        steps: 1,
        photo: photo,
      );
      expect(estimate()!.measured, isFalse);
      for (final ms in [14800, 13900, 15200]) {
        perf.record(
          cardId: card.id,
          recipeId: 'instant',
          width: 512,
          height: 512,
          steps: 1,
          totalMs: ms,
          peakMb: 4260,
        );
      }
      final measured = estimate()!;
      expect(measured.measured, isTrue);
      expect(measured.seconds, 15);
      expect(measured.samples, 3);
      expect(measured.peakMb, 4260);
      expect(measured.label, '~15 s neste aparelho');
      // A edição de foto tem a própria conta: o texto para imagem não vale para ela.
      expect(estimate(photo: true)!.measured, isFalse);
    });

    test('rótulos curtos', () {
      expect(formatEstimate(12), '~12 s');
      expect(formatEstimate(54), '~54 s');
      expect(formatEstimate(60), '~1 min');
      expect(formatEstimate(272), '~4 min 30 s');
    });
  });
}
