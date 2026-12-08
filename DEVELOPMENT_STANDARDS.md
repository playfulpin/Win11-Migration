# Software Development Standards & Collaboration Policy

**Document Version:** 1.0\
**Effective Date:** 2026-12-04\
**Status:** Proposed

------------------------------------------------------------------------

## 1. Version Management

Version management is mandatory and strictly enforced.

### 1.1 Version Numbering

Use Semantic Versioning:

`MAJOR.MINOR.PATCH`

-   **MAJOR:** Incompatible changes, architectural redesign, or breaking
    changes.
-   **MINOR:** New functionality or significant enhancements that
    maintain backward compatibility.
-   **PATCH:** Bug fixes, minor improvements, and corrections.

### 1.2 Version Increment Policy

1.  Every development iteration MUST result in a version number
    increment.
2.  Version numbers MUST NEVER be reused.
3.  Version numbers MUST be updated in all relevant project files.
4.  Every delivered release MUST have a unique version.
5.  Version numbers in documentation, source headers, and configuration
    files MUST remain consistent.
6.  No changes may be delivered under an existing version number.

### 1.3 Source File Header

Every executable source file MUST contain a version declaration in its
comment header.

Required format:

``` text
# Version:  0.1.8
# Updated:  2026-12-04 CST
```

Rules:

-   Version MUST reflect the current iteration.
-   Updated MUST reflect the actual date of modification.
-   Time zone MUST be explicitly identified.
-   The header MUST be updated whenever the file changes.
-   Files without version information are considered non-compliant.

### 1.4 Changelog

Every iteration MUST update `CHANGELOG.md`.

Each entry MUST include:

-   Version number.
-   Date.
-   Summary of changes.
-   New functionality.
-   Bug fixes.
-   Breaking changes, if any.

------------------------------------------------------------------------

## 2. Development Iterations

Development MUST follow clearly defined iterations.

Each iteration MUST have:

1.  Iteration identifier.
2.  Defined objectives.
3.  Scope of changes.
4.  List of affected files.
5.  Implementation.
6.  Testing and verification.
7.  Updated documentation.
8.  Version increment.
9.  Delivery package.

An iteration is not considered complete until all applicable
requirements are satisfied.

### 2.1 Scope Control

-   Implement only changes agreed upon for the current iteration.
-   Do not introduce unrelated modifications.
-   Do not perform unsolicited refactoring.
-   Identify potential improvements separately and request approval
    before implementation.
-   Report any discovered issues outside the current scope.

------------------------------------------------------------------------

## 3. Source Code Quality

All code MUST follow the established project conventions.

General requirements:

-   Consistent naming conventions.
-   Modular and maintainable architecture.
-   Meaningful function and variable names.
-   Clear documentation and comments.
-   Explicit error handling.
-   No unnecessary code duplication.
-   No unexplained hardcoded values.
-   No unused functions or variables.
-   No silent failure conditions.

All applicable linters and static analysis tools MUST be executed before
delivery.

Existing functionality MUST NOT be broken by unrelated changes.

------------------------------------------------------------------------

## 4. Testing and Verification

Every iteration MUST include appropriate testing.

Minimum requirements:

1.  Syntax validation.
2.  Static analysis / linting.
3.  Unit tests, where applicable.
4.  Integration tests, where applicable.
5.  Regression testing.
6.  Verification of newly introduced functionality.

Testing results MUST be reported.

A test MUST NOT be reported as successful unless it has actually been
executed.

Known limitations and unresolved issues MUST be documented.

------------------------------------------------------------------------

## 5. Change Management and Approval

**The user retains exclusive control over project changes and
publication.**

### 5.1 No Unauthorized Commits

-   NO Git commits without explicit user approval.
-   NO GitHub pushes without explicit user approval.
-   NO branch merges without explicit user approval.
-   NO releases or tags without explicit user approval.
-   NO modifications to the user's repository without authorization.

This requirement is absolute.

### 5.2 Review and Approval Process

The development workflow MUST follow this sequence:

1.  Developer implements the agreed changes.
2.  Developer performs verification and testing.
3.  Developer prepares the delivery package.
4.  Developer provides a change summary.
5.  User reviews and tests the changes.
6.  User explicitly approves the iteration.
7.  Only then may authorized Git operations proceed.

Silence, receipt of files, or a request for further modifications MUST
NOT be interpreted as approval.

### 5.3 User Ownership

The user makes all final decisions regarding:

-   Source code acceptance.
-   Version publication.
-   Git commits.
-   GitHub pushes.
-   Branch management.
-   Release publication.

------------------------------------------------------------------------

## 6. Delivery Requirements

Every completed iteration MUST provide a self-contained delivery
package.

Depending on the project, the package MUST include:

-   All modified source files.
-   All newly created files.
-   Updated `README.md`, if necessary.
-   Updated `CHANGELOG.md`.
-   Updated version declarations.
-   Required configuration or supporting files.

### 6.1 Delivery Format

Unless otherwise agreed:

-   Deliver changes as a single ZIP archive.
-   Preserve the project directory structure.
-   Include only necessary project files.
-   Exclude temporary files, caches, and unnecessary build artifacts.
-   Do not require the user to manually reconstruct individual changes.

### 6.2 Delivery Summary

Every delivery MUST include:

1.  Current version.
2.  Previous version.
3.  Summary of changes.
4.  List of modified and added files.
5.  Testing performed and results.
6.  Known limitations.
7.  Installation or update instructions, if needed.

------------------------------------------------------------------------

## 7. Communication and Reporting

Communication MUST be clear, concise, and technically precise.

Requirements:

-   Do not repeatedly request information already provided.
-   Do not ask the user to repeat previously established requirements.
-   Identify blockers immediately.
-   Report technical limitations honestly.
-   Do not claim completion without verification.
-   Distinguish implemented functionality from proposed functionality.
-   Do not silently change agreed requirements.

If a task cannot be completed, report the limitation rather than
repeatedly attempting ineffective alternatives.

------------------------------------------------------------------------

## 8. Definition of Done

An iteration is COMPLETE only when:

-   [ ] All agreed objectives are implemented.
-   [ ] Version numbers are incremented.
-   [ ] Source file headers are updated.
-   [ ] `CHANGELOG.md` is updated.
-   [ ] Documentation is updated where necessary.
-   [ ] Applicable tests are executed.
-   [ ] All test results are reported.
-   [ ] Delivery package is prepared.
-   [ ] Change summary is provided.
-   [ ] User receives the complete deliverable.

**Completion of development does not constitute approval for
publication.**

------------------------------------------------------------------------

## 9. Governing Principle

The user's explicit requirements and approval take precedence over
developer convenience, assumptions, and autonomous decisions.

No implementation decision may silently override an established project
requirement.

When clarification is necessary, stop and ask before proceeding.
