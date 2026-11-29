import 'package:stow_codecs/stow_codecs.dart';

enum HomeLayout {
  masonryGrid,
  simpleGrid,
  list;

  static const codec = EnumCodec(values);
}
