import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MainWindowHolder } from '../floating/WindowHolder';
import { FloatingHost } from '../floating/FloatingHost';

const DOMAIN: number = 0x0001;
const TAG: string = 'KgdPlayer';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'KgdPlayer onCreate');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      const win: window.Window = windowStage.getMainWindowSync();
      // Expose the main window so the main page can minimize / restore it together with the
      // system-level floating mini bar (TYPE_FLOAT).
      MainWindowHolder.set(win);
      win.setWindowBackgroundColor('#080B14');
      win.resize(1280, 860).catch(() => {
        hilog.info(DOMAIN, TAG, 'window resize is not supported on this device');
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'window setup skipped');
    }
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load main page: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, TAG, 'KgdPlayer main page loaded');
    });
  }

  onWindowStageDestroy(): void {
    MainWindowHolder.set(null);
    // Never leave a global TYPE_FLOAT window behind when the window stage goes away: an
    // orphan floating window of a dead process makes the system window manager unstable.
    FloatingHost.destroyAll().catch(() => {
      // best effort cleanup
    });
  }

  onDestroy(): void {
    FloatingHost.destroyAll().catch(() => {
      // best effort cleanup
    });
  }
}
