GitHub could not verify every commit signature.

{{unverified_commits}}

### Sign the affected commits

1. [Set up commit signing in GitHub](https://docs.github.com/en/authentication/managing-commit-signature-verification/signing-commits).
2. If only the latest commit needs signing, run `git commit --amend -S --no-edit`. For earlier commits, run `git rebase -i <oldest-affected-commit>^` and mark each affected commit `edit`. At each stop, run `git commit --amend -S --no-edit` and `git rebase --continue`.
3. Push the updated branch with `git push --force-with-lease`.
