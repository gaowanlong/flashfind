/**
 * 已安装变体视图（InstalledVariantsPort → ModelInstaller 的 models/ 目录扫描）
 * ------------------------------------------------------------------
 * 供 AiBackendResolver 解析变体时查询：只认 models/<artifactId>/install.json 存在且
 * artifactId 与目录名一致的条目；临时目录（. 前缀）与无侧车目录忽略。
 */
import { isSafeArtifactId } from '../core/SafePath';
import { ModelInstaller } from './AiModelInstaller';
import { InstalledVariantsPort } from './AiBackendResolver';

export class InstalledModelVariants implements InstalledVariantsPort {
  private installer: ModelInstaller;
  private modelsDir: string;

  constructor(installer: ModelInstaller, modelsDir: string) {
    this.installer = installer;
    this.modelsDir = modelsDir;
  }

  async list(): Promise<string[]> {
    const metas = await this.installer.listInstalled(this.modelsDir);
    const out: string[] = [];
    for (let i = 0; i < metas.length; i++) {
      out.push(metas[i].artifactId);
    }
    return out;
  }

  dirOf(artifactId: string): string {
    if (!isSafeArtifactId(artifactId)) {
      return '';
    }
    return this.installer.artifactDirOf(artifactId, this.modelsDir);
  }
}
