#!/bin/sh

test_description='test git worktree move, remove, lock and unlock'

. ./test-lib.sh

test_expect_success 'setup' '
	test_commit init &&
	git worktree add source &&
	git worktree list --porcelain >out &&
	grep "^worktree" out >actual &&
	cat <<-EOF >expected &&
	worktree $(pwd)
	worktree $(pwd)/source
	EOF
	test_cmp expected actual
'

test_expect_success 'lock main worktree' '
	test_must_fail git worktree lock .
'

test_expect_success 'lock linked worktree' '
	git worktree lock --reason hahaha source &&
	echo hahaha >expected &&
	test_cmp expected .git/worktrees/source/locked
'

test_expect_success 'lock linked worktree from another worktree' '
	rm .git/worktrees/source/locked &&
	git worktree add elsewhere &&
	git -C elsewhere worktree lock --reason hahaha ../source &&
	echo hahaha >expected &&
	test_cmp expected .git/worktrees/source/locked
'

test_expect_success 'lock worktree twice' '
	test_must_fail git worktree lock source &&
	echo hahaha >expected &&
	test_cmp expected .git/worktrees/source/locked
'

test_expect_success 'lock worktree twice (from the locked worktree)' '
	test_must_fail git -C source worktree lock . &&
	echo hahaha >expected &&
	test_cmp expected .git/worktrees/source/locked
'

test_expect_success 'unlock main worktree' '
	test_must_fail git worktree unlock .
'

test_expect_success 'unlock linked worktree' '
	git worktree unlock source &&
	test_path_is_missing .git/worktrees/source/locked
'

test_expect_success 'unlock worktree twice' '
	test_must_fail git worktree unlock source &&
	test_path_is_missing .git/worktrees/source/locked
'

test_expect_success 'move non-worktree' '
	mkdir abc &&
	test_must_fail git worktree move abc def
'

test_expect_success 'move locked worktree' '
	git worktree lock source &&
	test_when_finished "git worktree unlock source" &&
	test_must_fail git worktree move source destination
'

test_expect_success 'move worktree' '
	git worktree move source destination &&
	test_path_is_missing source &&
	git worktree list --porcelain >out &&
	test_grep "^worktree.*/destination$" out &&
	test_grep ! "^worktree.*/source$" out &&
	git -C destination log --format=%s >actual2 &&
	echo init >expected2 &&
	test_cmp expected2 actual2
'

test_expect_success 'move main worktree' '
	test_must_fail git worktree move . def
'

test_expect_success 'move worktree to another dir' '
	mkdir some-dir &&
	git worktree move destination some-dir &&
	test_when_finished "git worktree move some-dir/destination destination" &&
	test_path_is_missing destination &&
	git worktree list --porcelain >out &&
	test_grep "^worktree.*/some-dir/destination$" out &&
	git -C some-dir/destination log --format=%s >actual2 &&
	echo init >expected2 &&
	test_cmp expected2 actual2
'

test_expect_success 'move locked worktree (force)' '
	test_when_finished "
		git worktree unlock flump || :
		git worktree remove flump || :
		git worktree unlock ploof || :
		git worktree remove ploof || :
		" &&
	git worktree add --detach flump &&
	git worktree lock flump &&
	test_must_fail git worktree move flump ploof" &&
	test_must_fail git worktree move --force flump ploof" &&
	git worktree move --force --force flump ploof
'

test_expect_success 'refuse to move worktree atop existing path' '
	>bobble &&
	git worktree add --detach beeble &&
	test_must_fail git worktree move beeble bobble
'

test_expect_success 'move atop existing but missing worktree' '
	git worktree add --detach gnoo &&
	git worktree add --detach pneu &&
	rm -fr pneu &&
	test_must_fail git worktree move gnoo pneu &&
	git worktree move --force gnoo pneu &&

	git worktree add --detach nu &&
	git worktree lock nu &&
	rm -fr nu &&
	test_must_fail git worktree move pneu nu &&
	test_must_fail git worktree --force move pneu nu &&
	git worktree move --force --force pneu nu
'

test_expect_success 'move a repo with uninitialized submodule' '
	git init withsub &&
	(
		cd withsub &&
		test_commit initial &&
		git -c protocol.file.allow=always \
			submodule add "$PWD"/.git sub &&
		git commit -m withsub &&
		git worktree add second HEAD &&
		git worktree move second third
	)
'

test_expect_success 'move an inactive but installed submodule with local edits' '
	test_config -C withsub submodule.sub.active false &&
	(
		cd withsub &&
		git -c protocol.file.allow=always -C third submodule update --init &&
		echo staged >third/sub/initial.t &&
		git -C third/sub add initial.t &&
		echo unstaged >third/sub/initial.t &&
		echo local >third/sub/untracked &&
		git -C third/sub status --porcelain >before &&
		git -C third/sub ls-files --stage >index-before &&
		mkdir -p deep/container &&
		git worktree move third deep/container/fourth &&
		test_path_is_missing third &&
		test_path_is_file deep/container/fourth/sub/.git &&
		git -C deep/container/fourth/sub status --porcelain >after &&
		git -C deep/container/fourth/sub ls-files --stage >index-after &&
		test_cmp before after &&
		test_cmp index-before index-after &&
		test_grep unstaged deep/container/fourth/sub/initial.t &&
		test_grep local deep/container/fourth/sub/untracked &&
		git worktree move --relative-paths deep/container/fourth third &&
		git -C third/sub status --porcelain >after &&
		test_cmp before after
	)
'

test_expect_success 'refuse to move a submodule with a mismatched backlink' '
	gitdir=$(git -C withsub/third/sub rev-parse --absolute-git-dir) &&
	value=$(git config --file "$gitdir/config" core.worktree) &&
	test_when_finished "git config --file \"$gitdir/config\" core.worktree \"$value\"" &&
	(
		cd withsub &&
		git config --file "$gitdir/config" core.worktree "$PWD/sub" &&
		test_must_fail git worktree move third deep/fourth 2>err &&
		test_grep "does not identify" err &&
		test_path_is_missing deep/fourth &&
		test_path_is_file third/sub/untracked
	)
'

test_expect_success 'refuse to move a submodule with a dependent worktree' '
	test_when_finished "git -C withsub/third/sub worktree remove \"$PWD/withsub/dependent\"" &&
	(
		cd withsub &&
		git -C third/sub worktree add --detach "$PWD/dependent" &&
		test_must_fail git worktree move third deep/fourth 2>err &&
		test_grep "with linked worktrees" err &&
		test_path_is_missing deep/fourth &&
		git -C dependent rev-parse --show-toplevel
	)
'

test_expect_success 'a destination conflict leaves the source and local edits in place' '
	(
		cd withsub &&
		mkdir -p occupied/third &&
		echo existing >occupied/third/marker &&
		test_must_fail git worktree move -f -f third occupied &&
		test_grep existing occupied/third/marker &&
		git -C third/sub status --porcelain >after &&
		test_cmp before after
	)
'

test_expect_success 'double force can move a locked checkout with an installed child' '
	gitdir=$(git -C withsub/third rev-parse --absolute-git-dir) &&
	test_when_finished "rm -f \"$gitdir/locked\"" &&
	(
		cd withsub &&
		git worktree lock third &&
		test_must_fail git worktree move -f third deep/fourth &&
		git worktree move -f -f third deep/fourth &&
		git -C deep/fourth/sub status --porcelain >after &&
		test_cmp before after &&
		test_path_is_file "$gitdir/locked" &&
		git worktree move -f -f deep/fourth third
	)
'

test_expect_success POSIXPERM,SANITY 'unwritable submodule metadata rolls back the directory move' '
	gitdir=$(git -C withsub/third/sub rev-parse --absolute-git-dir) &&
	test_when_finished "chmod u+w \"$gitdir\"" &&
	(
		cd withsub &&
		chmod a-w "$gitdir" &&
		test_must_fail git worktree move third deep/fourth 2>err &&
		test_grep "cannot prepare worktree metadata" err &&
		test_path_is_missing deep/fourth &&
		git -C third/sub status --porcelain >after &&
		test_cmp before after
	)
'

test_expect_success 'a late metadata write failure rolls back committed edits' '
	(
		cd withsub &&
		gitdir=$(git -C third/sub rev-parse --absolute-git-dir) &&
		cp "$gitdir/config" config-before &&
		cp third/sub/.git gitfile-before &&
		test_must_fail env GIT_TEST_WORKTREE_MOVE_FAIL_AFTER_FIRST_EDIT=1 \
			git worktree move third deep/fourth 2>err &&
		test_grep "cannot update worktree metadata" err &&
		test_path_is_missing deep/fourth &&
		test_cmp config-before "$gitdir/config" &&
		test_cmp gitfile-before third/sub/.git &&
		git -C third/sub status --porcelain >after &&
		test_cmp before after &&
		git worktree move third deep/fourth &&
		git worktree move deep/fourth third
	)
'

test_expect_success 'remove main worktree' '
	test_must_fail git worktree remove .
'

test_expect_success 'remove locked worktree' '
	git worktree lock destination &&
	test_when_finished "git worktree unlock destination" &&
	test_must_fail git worktree remove destination
'

test_expect_success 'remove worktree with dirty tracked file' '
	echo dirty >>destination/init.t &&
	test_when_finished "git -C destination checkout init.t" &&
	test_must_fail git worktree remove destination
'

test_expect_success 'remove worktree with untracked file' '
	: >destination/untracked &&
	test_must_fail git worktree remove destination
'

test_expect_success 'remove worktree with untracked file and status.showUntrackedFiles=no' '
	test_config status.showUntrackedFiles no &&
	test_must_fail git worktree remove destination &&
	test_path_is_file destination/untracked
'

test_expect_success 'force remove worktree with untracked file' '
	git worktree remove --force destination &&
	test_path_is_missing destination
'

test_expect_success 'remove missing worktree' '
	git worktree add to-be-gone &&
	test -d .git/worktrees/to-be-gone &&
	mv to-be-gone gone &&
	git worktree remove to-be-gone &&
	test_path_is_missing .git/worktrees/to-be-gone
'

test_expect_success 'NOT remove missing-but-locked worktree' '
	git worktree add gone-but-locked &&
	git worktree lock gone-but-locked &&
	test -d .git/worktrees/gone-but-locked &&
	mv gone-but-locked really-gone-now &&
	test_must_fail git worktree remove gone-but-locked &&
	test_path_is_dir .git/worktrees/gone-but-locked
'

test_expect_success 'proper error when worktree not found' '
	for i in noodle noodle/bork
	do
		test_must_fail git worktree lock $i 2>err &&
		test_grep "not a working tree" err || return 1
	done
'

test_expect_success 'remove locked worktree (force)' '
	git worktree add --detach gumby &&
	test_when_finished "git worktree remove gumby || :" &&
	git worktree lock gumby &&
	test_when_finished "git worktree unlock gumby || :" &&
	test_must_fail git worktree remove gumby &&
	test_must_fail git worktree remove --force gumby &&
	git worktree remove --force --force gumby
'

test_expect_success 'remove cleans up .git/worktrees when empty' '
	git init moog &&
	(
		cd moog &&
		test_commit bim &&
		git worktree add --detach goom &&
		test_path_exists .git/worktrees &&
		git worktree remove goom &&
		test_path_is_missing .git/worktrees
	)
'

test_expect_success 'remove a repo with uninitialized submodule' '
	test_config_global protocol.file.allow always &&
	(
		cd withsub &&
		git worktree add to-remove HEAD &&
		git worktree remove to-remove
	)
'

test_expect_success 'not remove a repo with initialized submodule' '
	test_config_global protocol.file.allow always &&
	(
		cd withsub &&
		git worktree add to-remove HEAD &&
		git -C to-remove submodule update &&
		test_must_fail git worktree remove to-remove
	)
'

test_expect_success 'move worktree with absolute path to relative path' '
	test_config worktree.useRelativePaths false &&
	git worktree add ./absolute &&
	git worktree move --relative-paths absolute relative &&
	echo "gitdir: ../.git/worktrees/absolute" >expect &&
	test_cmp expect relative/.git &&
	echo "../../../relative/.git" >expect &&
	test_cmp expect .git/worktrees/absolute/gitdir &&
	test_config worktree.useRelativePaths true &&
	git worktree move relative relative2 &&
	echo "gitdir: ../.git/worktrees/absolute" >expect &&
	test_cmp expect relative2/.git &&
	echo "../../../relative2/.git" >expect &&
	test_cmp expect .git/worktrees/absolute/gitdir
'

test_expect_success 'move worktree with relative path to absolute path' '
	test_config worktree.useRelativePaths true &&
	git worktree move --no-relative-paths relative2 absolute &&
	echo "gitdir: $(pwd)/.git/worktrees/absolute" >expect &&
	test_cmp expect absolute/.git &&
	echo "$(pwd)/absolute/.git" >expect &&
	test_cmp expect .git/worktrees/absolute/gitdir
'

test_expect_success SYMLINKS 'remove a linked worktree with a directory symlink as .git' '
	git worktree add -b symlink-branch symlink-worktree &&
	rm symlink-worktree/.git &&
	ln -s ../.git/worktrees/symlink-worktree symlink-worktree/.git &&
	test_cmp_rev "$(git -C symlink-worktree rev-parse HEAD)" symlink-branch &&
	git worktree remove symlink-worktree &&
	test_path_is_missing symlink-worktree &&
	test_path_is_missing .git/worktrees/symlink-worktree &&
	git show-ref --verify refs/heads/symlink-branch
'

test_expect_success SYMLINKS 'refuse to remove a worktree whose .git symlink points to the wrong directory' '
	git worktree add -b wrong-branch wrong-target &&
	rm wrong-target/.git &&
	ln -s ../.git wrong-target/.git &&
	test_must_fail git worktree remove wrong-target 2>err &&
	test_grep "does not point back" err &&
	test -L wrong-target/.git &&
	test_path_is_dir .git/worktrees/wrong-target
'

test_expect_success SYMLINKS 'move a linked worktree with a directory symlink as .git' '
	git worktree add -b move-link-branch move-link &&
	rm move-link/.git &&
	ln -s ../.git/worktrees/move-link move-link/.git &&
	echo local-content >move-link/local-data &&
	mkdir -p deeper &&
	git worktree move --relative-paths move-link deeper/moved-link &&
	test_path_is_missing move-link &&
	test -L deeper/moved-link/.git &&
	test_cmp_rev "$(git -C deeper/moved-link rev-parse HEAD)" move-link-branch &&
	echo local-content >expect &&
	test_cmp expect deeper/moved-link/local-data &&
	git worktree move --no-relative-paths deeper/moved-link move-link &&
	test -L move-link/.git &&
	test_cmp expect move-link/local-data
'

test_expect_success SYMLINKS 'directory symlink requires a backlink to the .git entry' '
	git worktree add -b bad-backlink bad-backlink &&
	admin=.git/worktrees/bad-backlink &&
	rm bad-backlink/.git &&
	ln -s ../"$admin" bad-backlink/.git &&
	cp "$admin/gitdir" saved-backlink &&
	echo "$(pwd)/bad-backlink" >"$admin/gitdir" &&
	test_must_fail git worktree remove -f bad-backlink 2>err &&
	test_grep "invalid worktree backlink" err &&
	test_must_fail git worktree move bad-backlink bad-backlink-moved 2>err &&
	test_grep "invalid worktree backlink" err &&
	test -L bad-backlink/.git &&
	test_path_is_missing bad-backlink-moved &&
	mv saved-backlink "$admin/gitdir" &&
	git worktree remove bad-backlink
'

test_expect_success SYMLINKS 'move updates core.worktree in a linked checkout' '
	git worktree add --detach configured &&
	git config extensions.worktreeConfig true &&
	rm configured/.git &&
	ln -s ../.git/worktrees/configured configured/.git &&
	git -C configured config --worktree core.worktree "$(pwd)/configured" &&
	git worktree move configured relocated-configured &&
	echo "$(pwd)/relocated-configured" >expect &&
	git -C relocated-configured rev-parse --show-toplevel >actual &&
	test_cmp expect actual &&
	git -C relocated-configured config --worktree core.worktree ../../../relocated-configured &&
	git worktree move relocated-configured deeper/configured &&
	echo "$(pwd)/deeper/configured" >expect &&
	git -C deeper/configured rev-parse --show-toplevel >actual &&
	test_cmp expect actual
'

test_expect_success 'move refuses a mismatched checkout-specific core.worktree' '
	git worktree add --detach mismatched &&
	git -C mismatched config --worktree core.worktree "$(pwd)" &&
	test_must_fail git worktree move mismatched other-place &&
	test_path_is_dir mismatched &&
	test_path_is_missing other-place
'

test_done
