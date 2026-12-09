import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/utils/file_name_text.dart';

/// A generated file name keeps a Romanian title readable: its letters are
/// written plain, not each cut out.
void main() {
  test('Romanian letters are written as their plain letter, both s and t '
      'forms and both cases', () {
    expect(fileNameText('Peștera'), 'Pestera');
    expect(fileNameText('Peştera'), 'Pestera');
    expect(fileNameText('ăâîșțĂÂÎȘȚşţŞŢ'), 'aaistAAISTstST');
    expect(fileNameText('Peștera Mică'), 'Pestera_Mica');
  });

  test('other accented letters are written plain as well', () {
    expect(fileNameText('Höhle Ördög'), 'Hohle_Ordog');
    expect(fileNameText('Grotte de l’Élégance'), 'Grotte_de_l’Elegance');
    expect(fileNameText('Straße'), 'Strasse');
  });

  test('only what a file system refuses or a shell splits on is replaced', () {
    expect(fileNameText(r'a/b\c:d*e?f"g<h>i|j'), 'a_b_c_d_e_f_g_h_i_j');
    expect(fileNameText('tab\there\nnew'), 'tab_here_new');
    expect(fileNameText('Sala (mare) #2 - 3.5'), 'Sala_(mare)_#2_-_3.5');
    expect(fileNameText('Пещера'), 'Пещера');
  });

  test('trailing dots go and an empty name falls back', () {
    expect(fileNameText('Sala...'), 'Sala');
    expect(fileNameText(''), 'file');
    expect(fileNameText('///', fallback: 'trip'), 'trip');
  });
}
