// Holds the application main window reference so the main page can minimize / restore it
// when the system-level floating bar is shown or expanded.

import { window } from '@kit.ArkUI';

export class MainWindowHolder {
  private static mainWindow: window.Window | null = null;

  static set(win: window.Window | null): void {
    MainWindowHolder.mainWindow = win;
  }

  static get(): window.Window | null {
    return MainWindowHolder.mainWindow;
  }
}
