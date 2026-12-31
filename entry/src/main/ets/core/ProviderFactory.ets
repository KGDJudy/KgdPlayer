// Creates the right MediaClient for a configured source kind.

import { SourceConfig, providerOfKind, Providers } from '../model/Types';
import { MediaClient } from './Provider';
import { EmbyClient } from './EmbyClient';
import { PlexClient } from './PlexClient';
import { FnosClient } from './FnosClient';
import { NavidromeClient } from './NavidromeClient';

export function createClient(source: SourceConfig): MediaClient {
  const provider: string = providerOfKind(source.kind);
  if (provider === Providers.PLEX) {
    return new PlexClient(source);
  }
  if (provider === Providers.FNOS) {
    return new FnosClient(source);
  }
  if (provider === Providers.SUBONIC) {
    return new NavidromeClient(source);
  }
  return new EmbyClient(source);
}
