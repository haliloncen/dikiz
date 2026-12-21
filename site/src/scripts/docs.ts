// Script entry for docs pages: shared start-up, collapsible navigation, outline tracking and the search box.
import './start';
import { mountLookup } from './docs-lookup';
import { folds, outlineFollows } from './docs-folds';

folds();
outlineFollows();
mountLookup();
