# Contributing

Issues and pull requests are welcome.

1. Set up the project with [`docs/guides/local-setup.md`](docs/guides/local-setup.md).
2. Read [`docs/guides/onboarding.md`](docs/guides/onboarding.md) for the layout, the conventions and
   the branch model. Work starts from `develop`.
3. For a change that touches more than one file, open an issue with a plan first. The template is
   in [`docs/standards/documentation.md`](docs/standards/documentation.md#plans).
4. Run the checks for the half you changed: `just be-lint` and `just be-test`, or `just fe-lint`,
   `just fe-build` and `just fe-test`.
5. Update the matching page in `docs/` in the same change.
