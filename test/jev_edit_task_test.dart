import 'package:flutter_test/flutter_test.dart';
import 'package:edge_jevification/core/ai_host.dart';
import 'package:edge_jevification/features/create/create_draft.dart';
import 'package:edge_jevification/features/create/image/photo_sheet.dart';

/// Edição do Jeveration: as seis tarefas do checkpoint, os três efeitos animados, quais pedem
/// legenda e o rótulo do chip da foto.
void main() {
  test(
    'as seis tarefas do paper, e só desenho e profundidade pedem legenda',
    () {
      expect(JevTask.edits.map((task) => task.wire), [
        'anime',
        'ghibli',
        'watercolor',
        'colorize',
        'hed',
        'depth',
      ]);
      expect(JevTask.values.where((task) => task.needsCaption), [
        JevTask.hed,
        JevTask.depth,
      ]);
    },
  );

  test('os três efeitos animados saem como GIF e dispensam texto', () {
    expect(JevTask.animations, [
      JevTask.gif3d,
      JevTask.gifFocus,
      JevTask.gifLight,
    ]);
    expect(
      JevTask.animations.map((task) => task.wire).toSet(),
      jevAnimatedTasks,
    );
    expect(JevTask.animations.any((task) => task.needsCaption), isFalse);
    expect(JevTask.values, hasLength(9));
    expect(JevTask.parse('giffocus'), JevTask.gifFocus);
    expect(JevTask.parse('nada'), isNull);
    expect(JevTask.parse(null), isNull);
  });

  test('a tarefa escolhida fica no rascunho e avisa quem ouve', () {
    final draft = CreateDraft();
    var notified = 0;
    draft.addListener(() => notified++);
    expect(draft.jevTask, JevTask.anime);
    draft.setJevTask(JevTask.colorize);
    expect(draft.jevTask, JevTask.colorize);
    expect(notified, 1);
    draft.dispose();
  });

  test('o chip da foto mostra a tarefa só no Jeveration', () {
    final draft = CreateDraft()..setJevTask(JevTask.ghibli);
    expect(draft.photoMode, PhotoMode.edit);
    expect(photoChipLabel(draft), 'Editar esta foto');
    expect(photoChipLabel(draft, jeveration: true), 'Ghibli');
    draft.setPhotoMode(PhotoMode.base);
    expect(photoChipLabel(draft, jeveration: true), startsWith('Base'));
    draft.dispose();
  });
}
