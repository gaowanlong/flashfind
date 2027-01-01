import { common, OpenLinkOptions, Want, wantConstant } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { FileKind, FileRecord } from '../core/Models';
import { PermissionService } from './PermissionService';
import { errorMessageOf, fileMissingMessage, isPermissionDeniedError } from '../core/FileErrors';
import { pathTag } from '../core/FileClassifier';
import { logWarn } from '../common/Log';

export class ActionResult {
  ok: boolean;
  message: string;

  constructor(ok: boolean, message: string = '') {
    this.ok = ok;
    this.message = message;
  }
}

const MIME_BY_EXT: Record<string, string> = {
  // 文档
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'md': 'text/markdown',
  'markdown': 'text/markdown',
  'log': 'text/plain',
  'rtf': 'application/rtf',
  'csv': 'text/csv',
  'tsv': 'text/tab-separated-values',
  'html': 'text/html',
  'htm': 'text/html',
  'xml': 'application/xml',
  'json': 'application/json',
  'yaml': 'application/yaml',
  'yml': 'application/yaml',
  'epub': 'application/epub+zip',
  'doc': 'application/msword',
  'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  // 图片
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'bmp': 'image/bmp',
  'ico': 'image/x-icon',
  'svg': 'image/svg+xml',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  // 视频
  'mp4': 'video/mp4',
  'm4v': 'video/mp4',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'avi': 'video/x-msvideo',
  'webm': 'video/webm',
  'flv': 'video/x-flv',
  'wmv': 'video/x-ms-wmv',
  // 音频
  'mp3': 'audio/mpeg',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'aac': 'audio/aac',
  'm4a': 'audio/mp4',
  'ogg': 'audio/ogg',
  'amr': 'audio/amr',
  // 压缩包
  'zip': 'application/zip',
  'rar': 'application/vnd.rar',
  '7z': 'application/x-7z-compressed',
  'tar': 'application/x-tar',
  'gz': 'application/gzip',
  'bz2': 'application/x-bzip2',
  'xz': 'application/x-xz',
  // 源码 / 文本
  'js': 'text/javascript',
  'mjs': 'text/javascript',
  'ts': 'text/plain',
  'ets': 'text/plain',
  'jsx': 'text/plain',
  'tsx': 'text/plain',
  'java': 'text/plain',
  'kt': 'text/plain',
  'py': 'text/x-python',
  'c': 'text/x-c',
  'h': 'text/x-c',
  'cpp': 'text/x-c++',
  'cs': 'text/plain',
  'go': 'text/plain',
  'rs': 'text/plain',
  'rb': 'text/plain',
  'php': 'text/plain',
  'sh': 'application/x-sh',
  'bat': 'text/plain',
  'css': 'text/css',
  'scss': 'text/plain',
  'sql': 'text/plain',
  'ini': 'text/plain',
  'conf': 'text/plain',
  'toml': 'text/plain',
  'properties': 'text/plain'
};

/** 常见扩展名到 MIME 的映射；未覆盖的类型按文件分类兜底，最后退回 application/octet-stream */
function mimeForRecord(rec: FileRecord): string {
  const mapped: string | undefined = MIME_BY_EXT[rec.ext];
  if (mapped !== undefined) {
    return mapped;
  }
  switch (rec.kind) {
    case FileKind.IMAGE:
      return 'image/*';
    case FileKind.VIDEO:
      return 'video/*';
    case FileKind.AUDIO:
      return 'audio/*';
    case FileKind.CODE:
      return 'text/plain';
    default:
      return 'application/octet-stream';
  }
}

/**
 * 桌面文件动作
 * ------------------------------------------------------------------
 * 打开：通过 viewData Want 拉起系统默认应用；先带 MIME 尝试，失败后再不带 type 重试
 *      （部分文件只有后缀能匹配到应用）；仍失败则回退为在文件管理器中显示并给出说明。
 *      文件夹则直接交给文件管理器打开。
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
    const type: string = mimeForRecord(rec);
    const wants: Want[] = [];
    wants.push({
      action: 'ohos.want.action.viewData',
      uri: uri,
      type: type,
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
    });
    if (type !== 'application/octet-stream') {
      wants.push({
        action: 'ohos.want.action.viewData',
        uri: uri,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
      });
    }
    let lastError: string = '';
    for (let i = 0; i < wants.length; i++) {
      try {
        await context.startAbility(wants[i]);
        return new ActionResult(true);
      } catch (error) {
        lastError = errorMessageOf(error as Object);
      }
    }
    // 没有可直接打开的应用：退回文件管理器并说明原因，避免「双击无反应」
    const revealed: ActionResult = await FileActions.reveal(context, rec);
    if (revealed.ok) {
      return new ActionResult(false, '没有可直接打开「' + rec.name + '」的应用，已在文件管理器中显示');
    }
    return new ActionResult(false, '无法打开「' + rec.name + '」' + (lastError.length > 0 ? '：' + lastError : ''));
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
        const detail: string = errorMessageOf(error as Object);
        logWarn('file-op', 'reveal failed path=' + pathTag(targetDir) + ' detail=' + detail);
        return new ActionResult(false, '无法在文件管理器中定位：' + (detail.length > 0 ? detail : '未找到文件管理器'));
      }
    }
  }

  static async copyText(text: string): Promise<ActionResult> {
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      await pasteboard.getSystemPasteboard().setData(data);
      return new ActionResult(true);
    } catch (error) {
      const detail: string = errorMessageOf(error as Object);
      return new ActionResult(false, '复制失败：' + (detail.length > 0 ? detail : '剪贴板不可用'));
    }
  }

  /**
   * 复制文件本身到系统剪贴板（可粘贴到聊天窗口发送，或在文件管理器中粘贴）。
   * ------------------------------------------------------------------
   * 剪贴板里放的是文件的 URI（file://docs/... 或沙箱 file://<bundle>/...），不是文本：
   *   - 写入后系统在保存剪贴板时校验复制方对该 URI 的读权限（闪搜经 Picker 持久化授权，
   *     索引范围内的文件均满足），并记录授权标记；
   *   - 其他应用读取剪贴板时，系统按该标记临时授予它读取此 URI 的权限，
   *     接收方据此读取文件内容，因此无需把文件字节塞进剪贴板，也无需搬运大文件；
   *   - 文件仍留在原位置，不产生副本。
   * 写入前先用 accessSync 确认文件仍存在且当前可访问，避免索引过期导致粘贴方拿到失效 URI。
   */
  static async copyFile(rec: FileRecord): Promise<ActionResult> {
    let accessible: boolean = false;
    try {
      accessible = fileIo.accessSync(rec.path);
    } catch (error) {
      if (isPermissionDeniedError(error as Object)) {
        return new ActionResult(false, '没有读取「' + rec.name + '」的权限，请在「索引设置」中重新授权后再试');
      }
      const detail: string = errorMessageOf(error as Object);
      return new ActionResult(false, '无法访问「' + rec.name + '」：' +
        (detail.length > 0 ? detail : '权限不足或文件已被移动'));
    }
    if (!accessible) {
      return new ActionResult(false, fileMissingMessage());
    }
    try {
      const uri: string = PermissionService.toOpenableUri(rec.path);
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_URI, uri);
      await pasteboard.getSystemPasteboard().setData(data);
      return new ActionResult(true, uri);
    } catch (error) {
      const detail: string = errorMessageOf(error as Object);
      return new ActionResult(false, '复制失败：' + (detail.length > 0 ? detail : '剪贴板不可用'));
    }
  }
}
