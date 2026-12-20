import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { uri } from '@kit.ArkTS';
import { normalizeDirPath } from '../core/FileClassifier';

export class PermissionOutcome {
  ok: boolean;
  message: string;

  constructor(ok: boolean, message: string = '') {
    this.ok = ok;
    this.message = message;
  }
}

/**
 * 权限与 URI 工具
 * ------------------------------------------------------------------
 * 鸿蒙第三方应用不能像 Windows 的 Everything 那样直接读取 NTFS MFT / USN 日志，
 * 因此采用「用户通过系统 Picker 授权目录 → 持久化只读授权 → 在授权范围内扫描」的合规模型：
 *   - pickFolder：DocumentViewPicker(FOLDER) 拉起系统文件选择器，由用户主动授权；
 *   - persistRead：把 Picker 返回的临时授权持久化（需要 ohos.permission.FILE_ACCESS_PERSIST）；
 *   - activateRead：应用/设备重启后激活已持久化授权；
 *   - revokeRead：移除索引位置时回收持久化授权。
 * 持久化不可用（设备能力或权限未授予）时自动降级为「仅本次会话有效」，UI 仍可正常搜索缓存。
 */
export class PermissionService {
  static canUseFolderPicker(): boolean {
    try {
      return canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection');
    } catch (error) {
      return false;
    }
  }

  static canPersist(): boolean {
    try {
      return canIUse('SystemCapability.FileManagement.AppFileService.FolderAuthorization');
    } catch (error) {
      return false;
    }
  }

  /** 拉起文件夹选择器；用户取消时返回空数组（不是错误） */
  static async pickFolder(context: common.UIAbilityContext): Promise<string[]> {
    if (!PermissionService.canUseFolderPicker()) {
      throw new Error('当前设备不支持选择文件夹');
    }
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const selected: string[] = await documentPicker.select(options);
    return selected;
  }

  /**
   * 目录枚举 / fs API 需要结构化 path，而不是带 scheme 的完整 URI。
   * 例：file://docs/storage/Users/currentUser/Desktop -> /storage/Users/currentUser/Desktop
   */
  static pathFromUri(uriText: string): string {
    try {
      return normalizeDirPath(new uri.URI(uriText).path);
    } catch (error) {
      return '';
    }
  }

  /**
   * 把扫描得到的路径还原为公共目录 URI，用于拉起文件管理器和打开文件。
   * 沙箱路径交给系统 fileUri；公共目录 /storage/... 使用 docs 授权命名空间。
   */
  static toOpenableUri(path: string): string {
    const clean: string = normalizeDirPath(path);
    if (clean.startsWith('/data/')) {
      try {
        return fileUri.getUriFromPath(clean);
      } catch (error) {
        return 'file://' + clean;
      }
    }
    if (clean.startsWith('file://')) {
      return clean;
    }
    const segments: string[] = clean.split('/');
    const encoded: string[] = [];
    for (let i = 0; i < segments.length; i++) {
      encoded.push(encodeURIComponent(segments[i]));
    }
    return 'file://docs' + encoded.join('/');
  }

  static async persistRead(uriText: string): Promise<PermissionOutcome> {
    if (!PermissionService.canPersist()) {
      return new PermissionOutcome(false, '设备不支持持久化授权');
    }
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uriText,
        operationMode: fileShare.OperationMode.READ_MODE
      };
      await fileShare.persistPermission([policy]);
      return new PermissionOutcome(true);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      return new PermissionOutcome(false, err.message ? err.message : '持久化授权失败');
    }
  }

  static async activateRead(uriText: string): Promise<PermissionOutcome> {
    if (!PermissionService.canPersist()) {
      return new PermissionOutcome(false, '设备不支持持久化授权');
    }
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uriText,
        operationMode: fileShare.OperationMode.READ_MODE
      };
      await fileShare.activatePermission([policy]);
      return new PermissionOutcome(true);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      return new PermissionOutcome(false, err.message ? err.message : '持久化授权已失效');
    }
  }

  static async revokeRead(uriText: string): Promise<void> {
    if (!PermissionService.canPersist()) {
      return;
    }
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uriText,
        operationMode: fileShare.OperationMode.READ_MODE
      };
      await fileShare.revokePermission([policy]);
    } catch (error) {
      // 回收失败不阻塞用户操作：本地索引与授权记录仍会被移除
    }
  }
}
