// Shared start-up for every page: appearance, system changes, in-view tracking, copy buttons and the pointer glow.
import { armCopyButtons } from './copy';
import { glow } from './glow';
import { followSystem, lookSwitch } from './look';
import { followView } from './onscreen';

lookSwitch();
followSystem();
followView();
armCopyButtons();
glow();
