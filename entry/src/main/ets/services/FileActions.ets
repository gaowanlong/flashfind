import { common, OpenLinkOptions, Want, wantConstant } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { FileKind, FileRecord } from '../core/Models';
import { PermissionService } from './PermissionService';

export class ActionResult {
  ok: boolean;
  message: string;

  constructor(ok: boolean, message: string = '') {
    this.ok = ok;
    this.message = message;
  }
}

/** 常见扩展名到 MIME 的映射；未覆盖的类型退回 application/octet-stream 交给系统选择器 */
function mimeForRecord(rec: FileRecord): string {
  switch (rec.ext) {
    case 'pdf':
      return 'application/pdf';
    case 'txt':
    case 'md':
    case 'markdown':
    case 'log':
      return 'text/plain';
    case 'csv':
      return 'text/csv';
    case 'html':
    case 'htm':
      return 'text/html';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'svg':
      return 'image/svg+xml';
    case 'mp4':
    case 'm4v':
      return 'video/mp4';
    case 'mov':
      return 'video/quicktime';
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'flac':
      return 'audio/flac';
    case 'zip':
      return 'application/zip';
    case 'doc':
      return 'application/msword';
    case 'docx':
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    case 'xls':
      return 'application/vnd.ms-excel';
    case 'xlsx':
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    case 'ppt':
      return 'application/vnd.ms-powerpoint';
    case 'pptx':
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    default:
      break;
  }
  switch (rec.kind) {
    case FileKind.IMAGE:
      return 'image/*';
    case FileKind.VIDEO:
      return 'video/*';
    case FileKind.AUDIO:
      return 'audio/*';
    case FileKind.DOCUMENT:
      return 'application/octet-stream';
    case FileKind.CODE:
      return 'text/plain';
    default:
      return 'application/octet-stream';
  }
}

/**
 * 桌面文件动作
 * ------------------------------------------------------------------
 * 打开：通过 viewData Want 拉起系统默认应用；文件夹则交给文件管理器打开。
 * 定位：通过 filemanager://openDirectory（官方 FAQ 方案）打开所在目录；
 *      失败时回退为显式拉起文件管理器并携带 fileUri 参数（不同版本可能不同，需真机验证）。
 * 复制：写入系统剪贴板。
 */
export class FileActions {
  static async open(context: common.UIAbilityContext, rec: FileRecord): Promise<ActionResult> {
    if (rec.isDir) {
      return FileActions.reveal(context, rec);
    }
    const uri: string = PermissionService.toOpenableUri(rec.path);
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: uri,
      type: mimeForRecord(rec),
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
    };
    try {
      await context.startAbility(want);
      return new ActionResult(true);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      return new ActionResult(false, '无法打开「' + rec.name + '」' + (err.message ? '：' + err.message : ''));
    }
  }

  static async reveal(context: common.UIAbilityContext, rec: FileRecord): Promise<ActionResult> {
    const targetDir: string = rec.isDir ? rec.path : rec.dir;
    const targetUri: string = PermissionService.toOpenableUri(targetDir);
    try {
      const options: OpenLinkOptions = {
        parameters: { 'fileUri': targetUri }
      };
      await context.openLink('filemanager://openDirectory', options);
      return new ActionResult(true);
    } catch (linkError) {
      // 回退：显式拉起文件管理器
      try {
        const want: Want = {
          bundleName: 'com.huawei.hmos.filemanager',
          abilityName: 'MainAbility',
          parameters: { 'fileUri': targetUri }
        };
        await context.startAbility(want);
        return new ActionResult(true);
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        return new ActionResult(false, '无法在文件管理器中定位：' + (err.message ? err.message : '未找到文件管理器'));
      }
    }
  }

  static async copyText(text: string): Promise<ActionResult> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      return new ActionResult(true);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      return new ActionResult(false, '复制失败：' + (err.message ? err.message : '剪贴板不可用'));
    }
  }
}
