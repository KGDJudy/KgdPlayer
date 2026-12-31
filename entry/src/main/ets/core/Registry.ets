// Runtime registry of per-source HTTP headers used when loading remote artwork.

export class SourceRegistry {
  private static headers: Map<string, Record<string, string>> = new Map<string, Record<string, string>>();

  static set(sourceId: string, headers: Record<string, string>): void {
    SourceRegistry.headers.set(sourceId, headers);
  }

  static get(sourceId: string): Record<string, string> {
    const h: Record<string, string> | undefined = SourceRegistry.headers.get(sourceId);
    if (h === undefined) {
      return {};
    }
    return h;
  }

  static has(sourceId: string): boolean {
    return SourceRegistry.headers.has(sourceId);
  }

  static remove(sourceId: string): void {
    SourceRegistry.headers.delete(sourceId);
  }
}
