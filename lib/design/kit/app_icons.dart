import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'app_design.dart';

/// Icons for actions that look different on each platform: SF Symbols style
/// glyphs for Liquid Glass, Material Symbols (rounded) for Material 3.
///
/// Domain icons that only exist in Material (perspective, straighten...) stay
/// in the screens that use them.
class AppIcons {
  const AppIcons._(this._glass);

  final bool _glass;

  static AppIcons of(BuildContext context) =>
      AppIcons._(AppDesign.of(context).isGlass);

  IconData get back =>
      _glass ? CupertinoIcons.chevron_back : Icons.arrow_back_rounded;
  IconData get close => _glass ? CupertinoIcons.xmark : Icons.close_rounded;
  IconData get check => _glass ? CupertinoIcons.checkmark : Icons.check_rounded;
  IconData get chevron =>
      _glass ? CupertinoIcons.chevron_forward : Icons.chevron_right_rounded;
  IconData get search => _glass ? CupertinoIcons.search : Icons.search_rounded;
  IconData get settings =>
      _glass ? CupertinoIcons.gear_alt : Icons.settings_outlined;
  IconData get share =>
      _glass ? CupertinoIcons.square_arrow_up : Icons.share_outlined;
  IconData get delete => _glass ? CupertinoIcons.trash : Icons.delete_outline;
  IconData get edit =>
      _glass ? CupertinoIcons.slider_horizontal_3 : Icons.tune_rounded;
  IconData get rename => _glass ? CupertinoIcons.pencil : Icons.edit_outlined;
  IconData get download =>
      _glass ? CupertinoIcons.arrow_down_to_line : Icons.download_outlined;
  IconData get more =>
      _glass ? CupertinoIcons.ellipsis : Icons.more_vert_rounded;
  IconData get camera =>
      _glass ? CupertinoIcons.camera : Icons.photo_camera_outlined;
  IconData get scan => _glass
      ? CupertinoIcons.doc_text_viewfinder
      : Icons.document_scanner_outlined;
  IconData get gallery =>
      _glass ? CupertinoIcons.photo_on_rectangle : Icons.photo_library_outlined;
  IconData get add =>
      _glass ? CupertinoIcons.plus : Icons.add_photo_alternate_outlined;
  IconData get text =>
      _glass ? CupertinoIcons.doc_text_search : Icons.text_snippet_outlined;
  IconData get export =>
      _glass ? CupertinoIcons.arrow_up_doc : Icons.ios_share_rounded;
  IconData get pdf =>
      _glass ? CupertinoIcons.doc_richtext : Icons.picture_as_pdf_outlined;
  IconData get image => _glass ? CupertinoIcons.photo : Icons.image_outlined;
  IconData get copy => _glass ? CupertinoIcons.doc_on_doc : Icons.copy_rounded;
  IconData get undo =>
      _glass ? CupertinoIcons.arrow_uturn_left : Icons.undo_rounded;
  IconData get rotate =>
      _glass ? CupertinoIcons.rotate_right : Icons.rotate_right_rounded;
  IconData get crop => _glass ? CupertinoIcons.crop : Icons.crop_rounded;
  IconData get filters =>
      _glass ? CupertinoIcons.color_filter : Icons.auto_fix_high_outlined;
  IconData get magic =>
      _glass ? CupertinoIcons.wand_stars : Icons.auto_awesome_outlined;
  IconData get flashAuto =>
      _glass ? CupertinoIcons.bolt_badge_a : Icons.flash_auto_rounded;
  IconData get flashOn => _glass ? CupertinoIcons.bolt_fill : Icons.flash_on;
  IconData get flashOff =>
      _glass ? CupertinoIcons.bolt_slash : Icons.flash_off_rounded;
  IconData get torch =>
      _glass ? CupertinoIcons.lightbulb_fill : Icons.highlight;
  IconData get adjust =>
      _glass ? CupertinoIcons.slider_horizontal_3 : Icons.tune_rounded;
  IconData get palette =>
      _glass ? CupertinoIcons.paintbrush : Icons.palette_outlined;
  IconData get theme =>
      _glass ? CupertinoIcons.circle_lefthalf_fill : Icons.dark_mode_outlined;
  IconData get language => _glass ? CupertinoIcons.globe : Icons.language;
  IconData get design =>
      _glass ? CupertinoIcons.square_stack_3d_up : Icons.style_outlined;
  IconData get info => _glass ? CupertinoIcons.info : Icons.info_outline;
  IconData get license =>
      _glass ? CupertinoIcons.doc_plaintext : Icons.description_outlined;
  IconData get storage =>
      _glass ? CupertinoIcons.archivebox : Icons.cleaning_services_outlined;
  IconData get speed =>
      _glass ? CupertinoIcons.speedometer : Icons.speed_rounded;
  IconData get hdr => _glass ? CupertinoIcons.sun_max : Icons.hdr_strong;
  IconData get megapixels =>
      _glass ? CupertinoIcons.viewfinder : Icons.photo_size_select_large;
  IconData get quality => _glass
      ? CupertinoIcons.arrow_up_left_arrow_down_right
      : Icons.high_quality_outlined;
  IconData get cropMode =>
      _glass ? CupertinoIcons.scope : Icons.format_shapes_outlined;
  IconData get selectAll =>
      _glass ? CupertinoIcons.checkmark_circle : Icons.select_all_rounded;
  IconData get code =>
      _glass ? CupertinoIcons.chevron_left_slash_chevron_right : Icons.code;
}
