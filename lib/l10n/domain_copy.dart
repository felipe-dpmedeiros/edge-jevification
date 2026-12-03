import '../core/catalog/capabilities.dart';
import '../core/catalog/image_format.dart';
import '../core/catalog/model_card.dart';
import '../features/create/create_draft.dart';
import 'localization.dart';

extension LocalizedPhotoMode on PhotoMode {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    PhotoMode.edit => l10n.photoEditMode,
    PhotoMode.base => l10n.photoBaseMode,
    PhotoMode.combine => l10n.photoCombineMode,
  };
}

extension LocalizedJevTask on JevTask {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    JevTask.anime || JevTask.ghibli => label,
    JevTask.watercolor => l10n.watercolor,
    JevTask.colorize => l10n.colorize,
    JevTask.hed => l10n.drawingToImage,
    JevTask.depth => l10n.depthToImage,
    JevTask.gif3d => l10n.photo3d,
    JevTask.gifFocus => l10n.focus,
    JevTask.gifLight => l10n.light,
  };

  String localizedSummary(AppLocalizations l10n) => switch (this) {
    JevTask.anime => l10n.animeSummary,
    JevTask.ghibli => l10n.ghibliSummary,
    JevTask.watercolor => l10n.watercolorSummary,
    JevTask.colorize => l10n.colorizeSummary,
    JevTask.hed => l10n.drawingSummary,
    JevTask.depth => l10n.depthSummary,
    JevTask.gif3d => l10n.photo3dSummary,
    JevTask.gifFocus => l10n.focusSummary,
    JevTask.gifLight => l10n.lightSummary,
  };
}

/// Style names are persisted in older drafts. Keep their keys stable.
String localizedStyle(String name, AppLocalizations l10n) => switch (name) {
  'Fotografia' => l10n.photography,
  'Cinema' => l10n.cinema,
  'Ilustração' => l10n.illustration,
  'Aquarela' => l10n.watercolor,
  'Minimal' => l10n.minimal,
  _ => name,
};

extension LocalizedAspect on ImageAspect {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    ImageAspect.square => l10n.square,
    ImageAspect.portrait => l10n.portrait,
    ImageAspect.landscape => l10n.landscape,
  };
}

extension LocalizedSizeTier on SizeTier {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    SizeTier.draft => l10n.draftSize,
    SizeTier.standard => l10n.standard,
    SizeTier.detail => l10n.detailSize,
  };
}

extension LocalizedCardRole on CardRole {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    CardRole.fast => l10n.fastRole,
    CardRole.balanced => l10n.balancedRole,
    CardRole.quality => l10n.qualityRole,
  };
}

extension LocalizedCommercial on Commercial {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    Commercial.yes => l10n.commercialYes,
    Commercial.no => l10n.commercialNo,
    Commercial.conditional => l10n.commercialConditional,
  };
}

extension LocalizedModelCard on ModelCard {
  String localizedSummary(AppLocalizations l10n) =>
      isJeveration ? l10n.jevCatalogSummary : summary;

  String localizedStepsLabel(AppLocalizations l10n, int steps) => isJeveration
      ? steps == 2
            ? l10n.reviewPasses
            : l10n.singlePass
      : l10n.stepCount(steps);
}

/// Only localize built-in catalog entries. External manifests supply their own copy.
extension LocalizedRecipe on Recipe {
  String localizedLabel(AppLocalizations l10n) => switch ((id, label)) {
    ('instant', 'Instantâneo') => l10n.instantMode,
    ('refined', 'Refinado') => l10n.refinedMode,
    _ => label,
  };

  String localizedSummary(AppLocalizations l10n) => switch ((id, label)) {
    ('instant', 'Instantâneo') => l10n.instantModeSummary,
    ('refined', 'Refinado') => l10n.refinedModeSummary,
    _ => summary,
  };
}

extension LocalizedAddon on AddOn {
  String localizedLabel(AppLocalizations l10n) =>
      id == 'vision' && label == 'Editar fotos' ? l10n.editPhotosAddon : label;

  String localizedSummary(AppLocalizations l10n) =>
      id == 'vision' && label == 'Editar fotos'
      ? l10n.editPhotosAddonSummary
      : summary;
}

extension LocalizedCapability on Capability {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    Capability.textToImage => l10n.capTextToImage,
    Capability.referenceEdit => l10n.capReferenceEdit,
    Capability.img2img => l10n.capImg2img,
    Capability.multiReference => l10n.capMultiReference,
    Capability.maskedFill => l10n.capMaskedFill,
    Capability.objectRemove => l10n.capObjectRemove,
    Capability.outpaint => l10n.capOutpaint,
    Capability.transparency => l10n.capTransparency,
    Capability.legibleText => l10n.capLegibleText,
    Capability.detailControl => l10n.capDetailControl,
    Capability.livePreview => l10n.capLivePreview,
    Capability.fastFinalDecode => l10n.capFastFinalDecode,
  };
}

String localizedPhotoIssue(
  AppLocalizations l10n,
  CapabilityState state,
  ModelCard? card,
) {
  if (l10n.localeName == 'pt' && state.reason != null) return state.reason!;
  if (state.readiness == Readiness.needsDownload) {
    return l10n.photoComponentMissing;
  }
  if (card == null) return l10n.chooseModelFirst;
  return switch (state.capability) {
    Capability.referenceEdit => l10n.modelCannotReference(card.name),
    Capability.img2img => l10n.modelCannotStartFromPhoto(card.name),
    Capability.multiReference => l10n.modelOnePhotoOnly(card.name),
    _ => l10n.modelDoesNotUsePhoto,
  };
}

String localizedGenerationMessage(
  AppLocalizations l10n,
  String? code,
  String message,
) {
  if (l10n.localeName == 'pt' || code == null) return message;
  return switch (code) {
    'EMPTY_PROMPT' => l10n.describeBeforeGenerating,
    'MODEL_NOT_INSTALLED' => l10n.modelRequiredForGeneration,
    'GENERATION_CANCELLED' => l10n.generationCancelled,
    'PROMPT_BLOCKED' => l10n.promptBlocked,
    'WORKER_DIED' => l10n.workerStopped,
    _ => l10n.generationFailedCode(code),
  };
}

/// Mensagens de erro do host Android (Kotlin), que chegam em português. Em português valem como vieram;
/// nos outros idiomas o código decide o texto, e um código desconhecido cai na mensagem genérica.
String localizedHostError(AppLocalizations l10n, String code, String? message) {
  if (l10n.localeName == 'pt' && message != null && message.isNotEmpty) {
    return message;
  }
  return switch (code) {
    'EMPTY_PROMPT' => l10n.describeBeforeGenerating,
    'MODEL_NOT_INSTALLED' => l10n.modelRequiredForGeneration,
    'GENERATION_CANCELLED' => l10n.generationCancelled,
    'PROMPT_BLOCKED' => l10n.promptBlocked,
    'WORKER_DIED' => l10n.workerStopped,
    'INSUFFICIENT_STORAGE' => l10n.hostErrorStorage,
    'GENERATION_BUSY' ||
    'INSTALL_BUSY' ||
    'MODEL_INSTALLING' ||
    'WORKER_BUSY' => l10n.hostErrorBusy,
    'INVALID_PATH' ||
    'INVALID_SOURCE' ||
    'SOURCE_NOT_FOUND' ||
    'DECODE_FAILED' ||
    'ORIENTATION_FAILED' ||
    'PICK_READ_FAILED' ||
    'EMPTY_OUTPUT' => l10n.hostErrorFile,
    'SOURCE_TOO_LARGE' => l10n.hostErrorTooLarge,
    'EXPORT_FAILED' || 'SAVE_FAILED' => l10n.hostErrorExport,
    'OUT_OF_MEMORY' => l10n.hostErrorMemory,
    'PICK_UNAVAILABLE' || 'PICK_IN_PROGRESS' => l10n.hostErrorPicker,
    _ => l10n.hostErrorGeneric(code),
  };
}

extension LocalizedLicense on LicenseInfo {
  /// A nota da licença do Jeveration vem do catálogo em português; os outros textos ficam como estão.
  String? localizedNote(AppLocalizations l10n) => note == null
      ? null
      : (note!.startsWith('Pesos do Jeveration') ? l10n.jevLicenseNote : note);
}
