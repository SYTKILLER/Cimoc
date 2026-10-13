/** 应用启动引导：种子数据初始化 + 图源目录加载。 */

import { SourceManager } from '../source/SourceManager';
import { SourceDao } from '../data/Daos';
import { Prefs } from '../data/Prefs';
import { Db } from '../data/Db';
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

export class AppBootstrap {
  private static seeded = false;

  static async init(context: common.UIAbilityContext): Promise<void> {
    if (AppBootstrap.seeded) {
      return;
    }
    AppBootstrap.seeded = true;
    const dao = new SourceDao(context);
    const existing = await dao.list();
    const have: Set<number> = new Set();
    for (const s of existing) {
      have.add(s.type);
    }
    for (const def of SourceManager.get().defaultSources()) {
      if (!have.has(def.type)) {
        await dao.insertOrReplace(def);
      }
    }
    // 图源目录：prefs（远程导入过）→ 内置 rawfile，解析后全部入库
    try {
      await SourceManager.get().init(context);
      await SourceManager.get().applyToDatabase(context);
      // 目录版本变化后的一次性清扫：不在目录的旧源自动停用（用户可左滑删除）
      await SourceManager.get().sweepStaleSources(context, SourceManager.get().catalogVersion());
    } catch (e) {
      // 目录加载失败不影响内置源使用
    }
    // 图片列表缓存一次性自愈（v1.4.4）：分页拼接/完成标志诚实化落地前入库的章节，
    // IMAGE_URL 只有第一页（约 50 张）却带 COMPLETE=1，缓存命中导致"每章只有前 50 张"。
    // 未下载章节统一重置 COMPLETE=0，交由 loadChapterImages 的完整性门在下次打开时
    // 重新解析全量；已下载章节走离线文件不受影响，保持原标志避免本地库漏显。
    try {
      const epochKey = 'pref_image_cache_epoch_v144';
      const epochVal = await Prefs.getString(context, epochKey, '');
      if (epochVal === '') {
        const store = await Db.get(context);
        await store.executeSql('UPDATE CHAPTER SET COMPLETE = 0 WHERE DOWNLOAD = 0');
        await Prefs.putString(context, epochKey, '1');
        hilog.info(0x0000, 'Cimoc', 'image cache selfheal done');
      }
    } catch (e) {
      // 自愈失败下次启动重试
      hilog.error(0x0000, 'Cimoc', 'image cache selfheal failed: %{public}s', String(e));
    }
    // 删除历史测试工具遗留的图片目录（数据行由 Db 首次打开时清理）
    try {
      const dir = `${context.filesDir}/download/999`;
      if (fs.accessSync(dir)) {
        fs.rmdirSync(dir);
      }
    } catch (e) {
      // 不影响启动
    }
  }
}
