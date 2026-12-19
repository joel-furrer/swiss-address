# Project checkpoint

Phase 8 remains open on `refactor/idiomatic-nixos`. The 0.3.0 candidate incorporates reviewed schema 010 tree `07e2316` at `79c2d97` plus version metadata and release instructions. [Public and native evidence](docs/proposals/nixos-refactoring-progress.md#frozen-public-qualification-for-cf583f3) includes accepted hosted reproduction. A native rollback exposed SQLSTATE 75022 on verified edition reactivation. Keep the [forward correction and release gates](docs/reviews/release-acceptance.md) separate from the frozen build. Qualify the exact versioned commit and retain the earlier results under their original inputs. DB-05 remains partial. Forgejo is inactive. No product integration or release approval.

SwissAddress [v0.2.1](https://github.com/joel-furrer/swiss-address/releases/tag/v0.2.1) is the current software release at `26918539c3fc2cd872cf8e9e2f7ebb5beb9e9fec`. [Release verification](http://localhost:3000/joel/swiss-address/issues/69)

[Work package #71](http://localhost:3000/joel/swiss-address/issues/71), milestone **Public operator documentation and independent qualification**, delivers the [public manual](https://joel-furrer.github.io/swiss-address/) and [independent qualification report](docs/qualification.md). The operator used published documentation at `32cc84f6869ff6fcfb4de4ba8921b92a5e0eaad0`. Branch `docs/71-verification` records the evidence.

The release and this installation qualification conclude the product-development phase. The manual identifies its reviewed documentation revision in the footer. The issue records final integration and deployment evidence alongside the [earlier deployment evidence](docs/acceptance.md). Future software releases follow the [maintainer procedure](CONTRIBUTING.md#release-procedure).
