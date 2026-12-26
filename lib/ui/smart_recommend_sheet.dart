/// 1.04.5 free 模式「三个点」面板顶部的智能推荐区。
///
/// - 时段问候 + 登录昵称 + 每日宜文案 + 引导语
/// - 新鲜 / 熟悉 / 默认 三种模式（接汽水手机端推荐流）
/// - 猜你喜欢 / Chill放松 / 快乐时光 / 通勤必听 / 驾车 / 洗澡 / 夜晚（场景推荐流）
/// 每个模式点击后拉取 30 首并设置推荐队列，播完自动续同类型下一批。
library;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/daily_copy.dart';
import '../core/lite_flags.dart';
import '../core/models.dart';
import '../player/music_player.dart';
import 'theme.dart';

/// 场景风格入口：名称 -> (汽水 preference, scene id, 图标)
const List<SceneStyle> kSceneStyles = <SceneStyle>[
  SceneStyle('猜你喜欢', 'default', null, Icons.auto_awesome_rounded, 0xFFFF7BA2),
  SceneStyle('Chill放松', 'default', '3', Icons.self_improvement_rounded, 0xFF8E9CFF),
  SceneStyle('快乐时光', 'default', '5', Icons.sentiment_very_satisfied_rounded, 0xFFFFC46B),
  SceneStyle('通勤必听', 'default', '1', Icons.directions_subway_rounded, 0xFF7CE0C0),
  SceneStyle('驾车', 'default', '33', Icons.directions_car_rounded, 0xFF7CB8FF),
  SceneStyle('洗澡', 'default', '41', Icons.shower_rounded, 0xFF6FD8E8),
  SceneStyle('夜晚', 'default', '40', Icons.nights_stay_rounded, 0xFFB18CFF),
  // 汽水手机端「按风格漫游」里的两个高频模式（scene id 来自车机网关 /feed/modes）：
  // DJ 模式 = 7，治愈 = 21。点开直接拉取对应推荐流，播完自动续同风格。
  SceneStyle('DJ模式', 'default', '7', Icons.audiotrack_rounded, 0xFFFF6BA9),
  SceneStyle('治愈', 'default', '21', Icons.spa_rounded, 0xFF7CE0C0),
];

class SceneStyle {
  final String name;
  final String preference;
  final String? scene;
  final IconData icon;
  final int color;
  const SceneStyle(this.name, this.preference, this.scene, this.icon, this.color);
}

/// 三种推荐模式
const List<ModeStyle> kModes = <ModeStyle>[
  ModeStyle('新鲜模式', 'fresh', Icons.explore_rounded, '发现没听过的歌'),
  ModeStyle('熟悉模式', 'familiar', Icons.favorite_rounded, '都是你爱的味道'),
  ModeStyle('默认模式', 'default', Icons.graphic_eq_rounded, '汽水为你精选'),
];

class ModeStyle {
  final String name;
  final String preference;
  final IconData icon;
  final String sub;
  const ModeStyle(this.name, this.preference, this.icon, this.sub);
}

/// 智能推荐卡片（嵌在 showMoreSheet 顶部）。
/// [onPicked] 在成功装载一批后回调，用于关闭面板 / 提示。
class SmartRecommendCard extends StatefulWidget {
  final MusicPlayer player;
  final QsAccount account;
  final Future<void> Function(String label) onPicked;
  /// 扫码登录入口：点击后拉起汽水扫码登录，登录成功由上层刷新账号。
  final Future<void> Function()? onLogin;

  const SmartRecommendCard({
    super.key,
    required this.player,
    required this.account,
    required this.onPicked,
    this.onLogin,
  });

  @override
  State<SmartRecommendCard> createState() => _SmartRecommendCardState();
}

class _SmartRecommendCardState extends State<SmartRecommendCard> {
  String? _loadingKey;

  Future<void> _pick({
    required String key,
    required String label,
    required String preference,
    String? scene,
  }) async {
    if (_loadingKey != null) return;
    setState(() => _loadingKey = key);
    try {
      final tracks = await widget.player.setSmartFeed(
        preference: preference,
        scene: scene,
        limit: 30,
      );
      // 设备隔离：记下这个模式拉到的歌单 id（供后续个性化/复用）。
      await Api.modeCacheIds(
        key,
        tracks.map((t) => t.id).where((s) => s.isNotEmpty).toList(),
      );
      if (mounted) setState(() => _loadingKey = null);
      await widget.onPicked('$label · ${tracks.length} 首');
    } catch (_) {
      if (mounted) setState(() => _loadingKey = null);
      await widget.onPicked('$label 暂时没取到推荐');
    }
  }

  @override
  Widget build(BuildContext context) {
    final nickname = widget.account.nickname.trim();
    final who = nickname.isEmpty ? '朋友' : nickname;
    return Container(
      margin: const EdgeInsets.fromLTRB(2, 4, 2, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _greetingBanner(who),
          const SizedBox(height: 14),
          _sectionTitle('选个模式听歌吧', icon: Icons.tune_rounded),
          const SizedBox(height: 10),
          _modeRow(),
          // 1.073：移除「按风格漫游」整块（场景风格网格）。
          if (Lite.styleRoam) ...[
            const SizedBox(height: 18),
            _sectionTitle('按风格漫游', icon: Icons.auto_awesome_rounded),
            const SizedBox(height: 10),
            _styleGrid(),
          ],
        ],
      ),
    );
  }

  /// 日期文案：11月30日 周一（与用户截图一致）。
  static const _week = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  String _todayLabel() {
    final now = DateTime.now();
    return '${now.month}月${now.day}日 ${_week[now.weekday - 1]}';
  }

  Widget _greetingBanner(String who) {
    final acc = widget.account;
    final logged = acc.loggedIn;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        // 青绿色一整块（用户要求）。
        gradient: const LinearGradient(
          colors: [Color(0xFF2E7D5B), Color(0xFF1E5C46)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 左：时段问候 + 每日宜（占满剩余宽度）
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1.073：移除时段问候（早上好/中午好…），改为独立账号昵称栏。
                if (Lite.greeting)
                  Text(
                    '${DailyCopy.greeting()}，${who}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  )
                else
                  Row(
                    children: [
                      const Icon(Icons.account_circle_rounded,
                          color: Colors.white, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          who,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                if (Lite.greeting) ...[
                  const SizedBox(height: 4),
                  Text(
                    DailyCopy.greetingLine(),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    DailyCopy.yiLine(),
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: Color(0xFFD6FFE9),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // 右：扫码登录 / 已登录头像 + 日期（与用户截图一致）
          _accountSide(logged, acc),
        ],
      ),
    );
  }

  Widget _accountSide(bool logged, QsAccount acc) {
    final avatar = acc.avatar.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 头像：登录后显示，未登录显示扫码占位
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
            image: (logged && avatar.isNotEmpty)
                ? DecorationImage(
                    image: NetworkImage(avatar), fit: BoxFit.cover)
                : null,
          ),
          child: (logged && avatar.isNotEmpty)
              ? null
              : const Icon(Icons.person_rounded,
                  color: Colors.white70, size: 30),
        ),
        const SizedBox(height: 9),
        // 已登录 / 扫码登录 按钮
        GestureDetector(
          onTap: logged ? null : () => widget.onLogin?.call(),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: logged
                  ? const Color(0xFF3A6EA5)
                  : Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  logged ? Icons.check_circle_rounded : Icons.qr_code_2_rounded,
                  color: Colors.white,
                  size: 15,
                ),
                const SizedBox(width: 5),
                Text(
                  logged ? '已登录' : '扫码登录',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _todayLabel(),
          style: TextStyle(
            fontSize: 11.5,
            color: Colors.white.withValues(alpha: 0.8),
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title, {required IconData icon}) {
    return Row(
      children: [
        Icon(icon, size: 15, color: Bubble.accent),
        const SizedBox(width: 7),
        Text(
          title,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ],
    );
  }

  Widget _modeRow() {
    return Row(
      children: kModes.map((m) {
        final loading = _loadingKey == m.preference;
        return Expanded(
          child: _modeCard(m, loading),
        );
      }).toList(),
    );
  }

  Widget _modeCard(ModeStyle m, bool loading) {
    return GestureDetector(
      onTap: () => _pick(
        key: m.preference,
        label: m.name,
        preference: m.preference,
      ),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    Bubble.accent.withValues(alpha: 0.35),
                    Bubble.accent.withValues(alpha: 0.12),
                  ],
                ),
              ),
              child: loading
                  ? const Padding(
                      padding: EdgeInsets.all(11),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(m.icon, color: Bubble.accent, size: 22),
            ),
            const SizedBox(height: 9),
            Text(
              m.name,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              m.sub,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                color: Colors.white.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _styleGrid() {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: kSceneStyles.map((s) {
        final loading = _loadingKey == 'scene_${s.scene ?? 'default'}';
        return _styleChip(s, loading);
      }).toList(),
    );
  }

  Widget _styleChip(SceneStyle s, bool loading) {
    final c = Color(s.color);
    return SizedBox(
      width: (MediaQuery.of(context).size.width - 68) / 3,
      child: GestureDetector(
        onTap: () => _pick(
          key: 'scene_${s.scene ?? 'default'}',
          label: s.name,
          preference: s.preference,
          scene: s.scene,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
          decoration: BoxDecoration(
            color: c.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.withValues(alpha: 0.25)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              loading
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: c),
                    )
                  : Icon(s.icon, color: c, size: 17),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  s.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
