import { WebRegistry, WebSlot } from '../../../../main/ets/web/WebHost';

@Entry
@Component
struct Index {
  private slot: WebSlot = WebRegistry.shared().getOrCreate('search', 'search');

  build() {
    Column() {
      // Observe the navigation without opening X or requiring an account.
      Web({ src: 'about:blank', controller: this.slot.controller })
        .onPageEnd(() => { this.slot.markLoadedByComponent(); })
        .onLoadIntercept((event: OnLoadInterceptEvent): boolean => {
          const url = event.data.getRequestUrl();
          if (url === 'about:blank') return false;
          const listener = WebRegistry.shared().onNavListener;
          if (listener !== undefined) listener(this.slot.slotKey, url, this.slot.kind);
          return true;
        })
    }
  }
}
