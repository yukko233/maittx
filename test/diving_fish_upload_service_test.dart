import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/services/network/diving_fish_upload_service.dart';

void main() {
  test('宴会场页面按 UTAGE 记录解析，供落雪上传', () {
    const html = '''
<div class="w_450 m_15 p_r f_0">
  <div class="music_utage_score_back pointer p_3">
    <form>
      <img class="h_20" src="/img/diff_utage.png">
      <div class="music_kind_icon_utage">
        <img class="h_25" src="/img/music_utage.png">
      </div>
      <div class="music_lv_block">14?</div>
      <div class="music_name_block">[宴]宴会歌曲</div>
      <div class="music_score_block w_112">100.0000%</div>
      <div class="music_score_block w_190">999 / 1000</div>
    </form>
  </div>
</div>
<div class="w_450 m_15 p_r f_0">
  <div class="music_utage_score_back pointer p_3">
    <form>
      <img class="h_20" src="/img/diff_utage.png">
      <div class="music_name_block">[宴]未游玩歌曲</div>
    </form>
  </div>
</div>
''';

    final records = DivingFishUploadService().parseHtml(
      html,
      difficultyIndex: 10,
    );

    expect(records, hasLength(1));
    expect(records.single['title'], '[宴]宴会歌曲');
    expect(records.single['type'], 'utage');
    expect(records.single['level_index'], 10);
    expect(records.single['achievements'], 100.0);
    expect(records.single['dxScore'], 999);
  });
}
