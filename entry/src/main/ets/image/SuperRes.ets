/**
 * SuperRes：Core Vision 图像超分（imageSuperResolution，起始版本 26.0.0）。
 * 手动按页触发：阅读器工具栏「高清增强」→ 当前页超分 → JPEG 落盘缓存；
 * 同一页再次显示时由磁盘缓存无缝替换原图（渐进增强，先显原图不占位）。
 *
 * 兼容性（必读）：本能力起始版本 26.0.0 高于工程 compatibleSdkVersion(6.1.1/24)，
 * 必须 lazy import——低版本设备上模块不存在，普通 import 会在启动期加载失败；
 * lazy 后仅在首次访问（enhance→ensureAnalyzer）时加载，而该路径被 isSupported()
 * 的 sdkApiVersion 门控拦住，低版本设备永不触达（兼容性指南推荐写法）。
 * 限制：输入 16~2047px（官方建议 ≤1024² 防超时，故尺寸门收紧到宽 ≤1200）、
 * 同进程不可并发（串行队列）、不支持模拟器、仅中国大陆设备（create 失败置位短路）。
 */

import lazy { imageSuperResolution, visionBase } from '@kit.CoreVisionKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit';
import { taskpool } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { calcDirSize, djb2Hex } from './ImageLoader';

const DOMAIN = 0x0000;
const TAG = 'SuperRes';
/** 超分缓存目录（cacheDir 相对），随「清理缓存」一并清理。 */
const SR_DIR_NAME = 'images_sr';
/** 尺寸门：官方建议输入 ≤1024² 防超时；放宽到宽 ≤1200 覆盖主流低清源，高 ≤2047 是 API 硬上限。 */
const SR_MAX_INPUT_W = 1200;
const SR_MAX_INPUT_H = 2047;
const SR_MIN_INPUT = 16;
/** 缓存图解码长边上限（px）：约束极端长图的显示内存，常规图（≤1400×2800）不受影响。 */
const SR_DECODE_MAX_EDGE = 2800;

/** enhance 结果语义，ReaderPage 据此分文案提示。 */
export enum SrOutcome {
  /** 超分完成并已落盘 */
  DONE = 0,
  /** 命中既有缓存（含并发去重后他人完成） */
  CACHED = 1,
  /** 尺寸超门（图已足够大或超出 API 限制） */
  SKIP_SIZE = 2,
  /** 设备不支持 / 服务异常 */
  FAILED = 3,
}

export class SuperRes {
  /** 分析器单例（模型常驻内存，绑定 ReaderPage 生命周期 release()）。 */
  private static analyzer: imageSuperResolution.ImageSRAnalyzer | null = null;
  /** create 失败置位（不支持地区/设备），后续调用短路不再重试。 */
  private static createFailed: boolean = false;
  private static creating: Promise<imageSuperResolution.ImageSRAnalyzer | null> | null = null;
  /** 串行队列：图像超分同一进程不可并发调用。 */
  private static queue: Promise<SrOutcome> = Promise.resolve(SrOutcome.DONE);
  private static srDir: string = '';

  /** 运行时门控：能力起始 API 26（platform 26.0.0），低版本返回 false 隐藏入口。 */
  static isSupported(): boolean {
    try {
      return deviceInfo.sdkApiVersion >= 26 || deviceInfo.distributionOSApiVersion >= 260000;
    } catch (e) {
      return false;
    }
  }

  private static dir(ctx: common.UIAbilityContext): string {
    if (SuperRes.srDir.length === 0) {
      SuperRes.srDir = `${ctx.cacheDir}/${SR_DIR_NAME}`;
    }
    try {
      if (!fs.accessSync(SuperRes.srDir)) {
        fs.mkdirSync(SuperRes.srDir, true);
      }
    } catch (e) {
      // ignore
    }
    return SuperRes.srDir;
  }

  private static cachePath(ctx: common.UIAbilityContext, url: string): string {
    // 与 ImageLoader 磁盘缓存同款 djb2 键；不同目录 + .sr.jpg 后缀，不会与原图缓存撞名
    return `${SuperRes.dir(ctx)}/${djb2Hex(url)}.sr.jpg`;
  }

  /** 轻量缓存探测（不解码），触发前去重用。 */
  static hasCache(ctx: common.UIAbilityContext, url: string): boolean {
    try {
      return fs.accessSync(SuperRes.cachePath(ctx, url));
    } catch (e) {
      return false;
    }
  }

  /** 读取缓存图。解码限长边（保比缩放），防极端长图撑爆显示内存。无缓存/失败返回 null。 */
  static async cached(ctx: common.UIAbilityContext, url: string): Promise<image.PixelMap | null> {
    let source: image.ImageSource | undefined = undefined;
    let file: fs.File | null = null;
    try {
      const path = SuperRes.cachePath(ctx, url);
      if (!fs.accessSync(path)) {
        return null;
      }
      file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      source = image.createImageSource(file.fd);
      if (source === undefined) {
        return null;
      }
      const info = await source.getImageInfo();
      const w = info.size.width;
      const h = info.size.height;
      let opts: image.DecodingOptions | undefined = undefined;
      if (w > 0 && h > 0 && Math.max(w, h) > SR_DECODE_MAX_EDGE) {
        let dw = w;
        let dh = h;
        if (w >= h) {
          dh = Math.round(h * SR_DECODE_MAX_EDGE / w);
          dw = SR_DECODE_MAX_EDGE;
        } else {
          dw = Math.round(w * SR_DECODE_MAX_EDGE / h);
          dh = SR_DECODE_MAX_EDGE;
        }
        opts = { desiredSize: { width: dw, height: dh } };
      }
      return opts === undefined ? await source.createPixelMap() : await source.createPixelMap(opts);
    } catch (e) {
      return null;
    } finally {
      try {
        if (source !== undefined) {
          source.release();
        }
      } catch (e) {
        // ignore
      }
      try {
        if (file !== null) {
          fs.closeSync(file);
        }
      } catch (e) {
        // ignore
      }
    }
  }

  /** 触发当前页超分（串行执行）。结果 JPEG(q95) 落盘；展示统一走 cached() 解码旁路。 */
  static enhance(ctx: common.UIAbilityContext, url: string, pm: image.PixelMap): Promise<SrOutcome> {
    if (!SuperRes.isSupported()) {
      return Promise.resolve(SrOutcome.FAILED);
    }
    const task: Promise<SrOutcome> = SuperRes.queue.then((): Promise<SrOutcome> => SuperRes.doEnhance(ctx, url, pm));
    SuperRes.queue = task.catch((): SrOutcome => SrOutcome.FAILED);
    return task;
  }

  private static async doEnhance(ctx: common.UIAbilityContext, url: string, pm: image.PixelMap): Promise<SrOutcome> {
    if (SuperRes.hasCache(ctx, url)) {
      return SrOutcome.CACHED;
    }
    let w = 0;
    let h = 0;
    try {
      const info = await pm.getImageInfo();
      w = info.size.width;
      h = info.size.height;
    } catch (e) {
      return SrOutcome.SKIP_SIZE;
    }
    if (w < SR_MIN_INPUT || h < SR_MIN_INPUT || w > SR_MAX_INPUT_W || h > SR_MAX_INPUT_H) {
      hilog.info(DOMAIN, TAG, 'skip by size %{public}dx%{public}d', w, h);
      return SrOutcome.SKIP_SIZE;
    }
    const analyzer = await SuperRes.ensureAnalyzer();
    if (analyzer === null) {
      return SrOutcome.FAILED;
    }
    const begin = Date.now();
    let packer: image.ImagePacker | null = null;
    try {
      const imageData: visionBase.ImageData = { pixelMap: pm };
      const request: visionBase.Request = { inputData: imageData };
      const resp = await analyzer.process(request);
      const out = resp.pixelMap;
      let data: ArrayBuffer = new ArrayBuffer(0);
      try {
        packer = image.createImagePacker();
        data = await packer.packToData(out, { format: 'image/jpeg', quality: 95 });
      } finally {
        // 结果不直接上屏（展示统一走磁盘解码旁路），立即释放超分 PixelMap
        out.release().catch((): void => {
        });
      }
      if (data.byteLength === 0) {
        return SrOutcome.FAILED;
      }
      const file = fs.openSync(SuperRes.cachePath(ctx, url),
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, data);
      fs.closeSync(file);
      hilog.info(DOMAIN, TAG, 'sr done %{public}dx%{public}d -> %{public}d bytes in %{public}d ms',
        w, h, data.byteLength, Date.now() - begin);
      return SrOutcome.DONE;
    } catch (e) {
      const err = e as BusinessError;
      hilog.error(DOMAIN, TAG, 'sr failed code %{public}d msg %{public}s', err.code, err.message);
      return SrOutcome.FAILED;
    } finally {
      if (packer !== null) {
        packer.release();
      }
    }
  }

  /** 分析器懒创建（首次访问此处才加载 CoreVisionKit 超分模块）。 */
  private static ensureAnalyzer(): Promise<imageSuperResolution.ImageSRAnalyzer | null> {
    if (SuperRes.analyzer !== null) {
      return Promise.resolve(SuperRes.analyzer);
    }
    if (SuperRes.createFailed) {
      return Promise.resolve(null);
    }
    if (SuperRes.creating === null) {
      SuperRes.creating = imageSuperResolution.ImageSRAnalyzer.create()
        .then((a: imageSuperResolution.ImageSRAnalyzer): imageSuperResolution.ImageSRAnalyzer => {
          SuperRes.analyzer = a;
          return a;
        })
        .catch((e: BusinessError): imageSuperResolution.ImageSRAnalyzer | null => {
          SuperRes.createFailed = true;
          hilog.error(DOMAIN, TAG, 'create analyzer failed code %{public}d msg %{public}s', e.code, e.message);
          return null;
        });
    }
    return SuperRes.creating;
  }

  /** 释放分析器（ReaderPage aboutToDisappear 调用；模型内存随阅读器退出归还）。 */
  static async release(): Promise<void> {
    if (SuperRes.analyzer !== null) {
      const a = SuperRes.analyzer;
      SuperRes.analyzer = null;
      SuperRes.creating = null;
      try {
        await a.destroy();
      } catch (e) {
        // ignore
      }
    }
  }

  /** 超分缓存占用（字节），与图片缓存合计展示于「清理缓存」。 */
  static async cacheSize(ctx: common.UIAbilityContext): Promise<number> {
    try {
      const bytes = await taskpool.execute(calcDirSize, SuperRes.dir(ctx)) as number;
      return bytes;
    } catch (e) {
      return 0;
    }
  }

  /** 清理超分缓存，返回释放字节数。不动 ImageLoader 原图缓存与下载目录。 */
  static async clearCache(ctx: common.UIAbilityContext): Promise<number> {
    const freed = await SuperRes.cacheSize(ctx);
    try {
      if (fs.accessSync(SuperRes.dir(ctx))) {
        await fs.rmdir(SuperRes.dir(ctx));
      }
      SuperRes.srDir = '';
    } catch (e) {
      // ignore
    }
    return freed;
  }
}
