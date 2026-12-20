import { SearchHit } from '../core/Models';

/**
 * LazyForEach 数据源：只在结果集整体替换时触发 onDataReloaded，
 * 选中态 / 悬停态由行组件自身处理，避免为每次选中重建全部行。
 */
export class FileDataSource implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private data: SearchHit[] = [];

  totalCount(): number {
    return this.data.length;
  }

  getData(index: number): SearchHit {
    return this.data[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const idx: number = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  setData(next: SearchHit[]): void {
    this.data = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  indexOfPath(path: string): number {
    for (let i = 0; i < this.data.length; i++) {
      if (this.data[i].record.path === path) {
        return i;
      }
    }
    return -1;
  }
}
