# Local ffier-impl patch

This is the `ffier-impl` 0.4.1 crate source, locally patched for feature-gated
library-definition entries. The patch makes disabled entries skip their
metadata-chain slot without resolving the registered type's metadata macro.

The upstream crate is available at <https://github.com/mtjhrc/ffier>. Remove
this override when an upstream release includes the conditional-entry fix.
