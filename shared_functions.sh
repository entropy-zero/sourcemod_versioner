function assert_no_changes {
    if ! git diff-index --quiet HEAD --; then
		echo "There are uncommited changes on this repository!"
		return 1
	fi

    return 0
}

function coagulate {
    echo "Checking for hidden autovisgroups..."
    grep -l -r --include "*.vmf" "\"visgroupautoshown\" \"0\"" . && { echo "Autovisgroup hidden!"; return 1; } || echo "All autovisgroups shown!"
}

function try_create_log_dir {
    [ -d "./logs" ] || {
        echo "No log directory found, running mkdir logs"
        mkdir logs
    }
}

function tag_most_recent_release {
    [ -z $1 ] && {
        echo "Please provide a tag name";
        echo "Example: tag_most_recent_release ez2_release-1.0.0";
        return 1
    }

    git tag $1 $(get_most_recent_tag_hash)
}

function get_most_recent_tag_hash {
    git fetch --all --quiet
    git merge-base origin/steam origin/master;
}

function try_interactive_merge_addon {
    [ -z $1 ] && {
        local branchname="merge/$(date +%s)";
    } || {
        local branchname="merge/workshop-${1}_$(date +%s)";
    }

    echo "Trying to run interactive merge for an addon...";
    [ -z $2 ] && {
        local original_branchname=$(git branch --show-current);
    } || {
        local original_branchname=$2;
        git checkout $original_branchname;
    }    
    
    echo "Current branch is: ${original_branchname}";
    echo "Working directory is: $(pwd)";
    interactive_merge_addon "${original_branchname}" "${branchname}" || {
        echo "Something went wrong!";
        echo "Resetting all changes...";
        git reset HEAD --hard;

        echo "Putting you back on your original branch...";
        git checkout ${original_branchname};
        return 1;
    };
}

function interactive_merge_addon {
    [ -z $1 ] && {
        echo "Missing original branch name";
        return 1
    }

    [ -z $2 ] && {
        echo "Missing new branch name";
        return 1
    }

    local original_branchname=$1;
    local branchname=$2;

    git checkout $(get_most_recent_tag_hash);
    git checkout -b "${branchname}" || { echo "Could not create new branch!"; return 1; };

    echo "Files in merge directory:";
    ls -al ./merge;

    echo "The contents of the 'merge' directory will be merged into the build."
    echo "Are you absolutely sure you want to do this? [y/n]";

    read CONFIRM;
    echo "${CONFIRM}";
 	if [ "${CONFIRM}" != "y" ]; then
        return 1;
    fi

    echo "Copying files out of merge directory...";
    cp -r ./merge/* ./ || return 1;

    echo "Staging all files for commit..."
    git add -A

    echo "Git status:"
    git status;

    echo "Files copied. A diff will be shown to you that represents all of the changes made. Please read through the diff an ensure there are no inappropriate changes.";
    echo "If the diff is large: Use the arrow keys to navigate the diff and press 'Q' when you are done. You will be prompted.";
    echo "Press enter if you understand.";
    read;

    git diff --staged || return 1;

    echo "Is the diff okay? [y/n]";

    read CONFIRM;
    echo "${CONFIRM}";
 	if [ "${CONFIRM}" == "y" ]; then
        echo "Committing with message: ${branchname}"
        git commit -m "${branchname}" || return 1;

        echo "Putting you back on your original branch...";
        git checkout ${original_branchname} || return 1;
		
        echo "Merging...";
        git merge "${branchname}" || return 1;

        echo "Cleaning up merge branch...";
        git branch -d "${branchname}" || return 1;

        return 0;
	fi   

    return 1;
}

function automated_package_build {
	# Uncommited Changes - Exit script if there uncommited changes
	if ! git diff-index --quiet HEAD --; then
		echo "There are uncommited changes on this repository."
		return 1
	fi

	git fetch $REMOTE

	## Iterate over list of branches and merge
	for BRANCH in $BRANCHES; do
		git merge $REMOTE/$BRANCH --no-edit
		assert_no_changes || git reset HEAD --hard
	done

	# Detect if there are any changes
	if [ "$(git rev-list --left-only --count HEAD...$REMOTE/steam)" -eq "0" ]; then
		echo "This branch is up to date with the latest content published to Steam!"
		return 0
	fi

	echo "Removing git hooks (interfere with versioning script)"
	rm -f ./.git/hooks/* || echo "Could not remove hooks directory"

	export SUMMARY=$(git log $REMOTE/steam..HEAD --oneline --format=%s --max-count=5)
	
	python -m sourcemod_versioner.tools.compile_maps --game="$(pwd)" --prefix="${PREFIX}" --phase="${PHASE}" $ADDITIONAL_MAP_COMPILE_ARGS

	# Build cubemaps. With no good way to measure, we will just wait 5 minutes
	export AUTOCUBEMAP_FILE_LINES=$(wc -l tools/autocubemap_ez2.txt | awk '{ print $1 }')
	if [ $AUTOCUBEMAP_FILE_LINES -lt 4 ] ;then
		echo "No maps to autocubemap this time."
	else
		powershell ./sourcemod_versioner/cubemaps.ps1
	fi

	echo "Removing git hooks (interfere with versioning script)"
	rm -f ./.git/hooks/* || echo "Could not remove hooks directory"

	export OLD_VERSION=$(cat latest_version.txt)

	python -m sourcemod_versioner.tools.create_version --game="$(pwd)" --prefix="${PREFIX}" --phase="${PHASE}" --summary="${SUMMARY}" --additional_gameinfo="$(pwd)/steam/gameinfo.txt" || { echo "create_version script exited with nonzero status code!"; return 1; }

	export NEWFOLDERNAME=$(git describe --tags --abbrev=0)

	# Write patchnotes for this release to the documents folder
	export NEW_VERSION=$(cat latest_version.txt)
	ls documents || mkdir documents
	export DOCUMENT_FILEPATH="./documents/${NEWFOLDERNAME}.md"
	python -m sourcemod_versioner.tools.document_version --game="$(pwd)" --prefix="${PREFIX}" --phase="${PHASE}" --summary="${SUMMARY}" --old_version="${OLD_VERSION}" --new_version="${NEW_VERSION}" --output_filepath="${DOCUMENT_FILEPATH}" || { echo "document_version script exited with nonzero status code!"; return 1; }
	git add $DOCUMENT_FILEPATH
	git commit -m "Added patchnotes at ${DOCUMENT_FILEPATH}"
	git push

	OLDFOLDERNAME=$(basename "$PWD")
	echo "The source workspace for this build is $OLDFOLDERNAME."
	echo "The destination directory for this build is $NEWFOLDERNAME."

	export NEWBRANCH="steam"

	export DRYRUN="n"

	# Store the current branch - we'll need it
	CURBRANCH=$(git branch --show-current)

	# Change directory to sourcemods
	cd ../

	# Use git to do a 'lightweight' copy
	echo "Running clone command..."
	clone_command="git clone ${OLDFOLDERNAME} ${NEWFOLDERNAME}"
	echo $clone_command
	eval $clone_command

	echo "Please be patient, this might take a while..."

	echo "Copying maps..."
	# TODO - We need a better way to pick WHICH maps!
	cp -r $OLDFOLDERNAME/maps/*.bsp $NEWFOLDERNAME/maps/
	mkdir $NEWFOLDERNAME/maps/graphs
	cp -r $OLDFOLDERNAME/maps/graphs/*.ain $NEWFOLDERNAME/maps/graphs/

	# Copy TGA files in maps and maps/stats_overview
	mkdir $NEWFOLDERNAME/maps/stats_overview
	cp -r $OLDFOLDERNAME/maps/*.tga $NEWFOLDERNAME/maps/
	cp -r $OLDFOLDERNAME/maps/stats_overview/*.tga $NEWFOLDERNAME/maps/stats_overview

	#echo "Copying models..."
	#cp -r $OLDFOLDERNAME/models $NEWFOLDERNAME/models
	#echo "Copying materials..."
	#cp -r $OLDFOLDERNAME/materials $NEWFOLDERNAME/materials
	#echo "Copying sounds..."
	#cp -r $OLDFOLDERNAME/sound $NEWFOLDERNAME/sound
	#echo "Copying resource files..."
	#cp -r $OLDFOLDERNAME/resource/* $NEWFOLDERNAME/resource/
	#echo "Copying gamepadui fonts..."
	#cp -r $OLDFOLDERNAME/gamepadui/fonts/* $NEWFOLDERNAME/gamepadui/fonts/
	#echo "Copying particles..."
	#cp -r $OLDFOLDERNAME/particles/* $NEWFOLDERNAME/particles/
	echo "Copying media..."
	cp -r $OLDFOLDERNAME/media/* $NEWFOLDERNAME/media/
	#echo "Copying scenes.image..."
	#cp -r $OLDFOLDERNAME/scenes/scenes.image $NEWFOLDERNAME/scenes

	# Copy all color correction files
	echo "Copying color correction files..."
	cp $OLDFOLDERNAME/*.raw $NEWFOLDERNAME/

	# If the gameinfo.txt isn't part of the repo, copy it from here
	if test -f "$NEWFOLDERNAME/gameinfo.txt"; then
	echo "gameinfo.txt already exists, skipping..."
	else
	cp $OLDFOLDERNAME/gameinfo.txt $NEWFOLDERNAME/gameinfo.txt
	fi

	# Change directory
	echo "Switch directory to $NEWFOLDERNAME"
	cd $NEWFOLDERNAME || { echo "Failed to change directory!"; return 1; }

	# Reset
	echo "Resetting to last commit..."
	git reset HEAD --hard

	# Remove the origin pointing at the original local repo and replace it with the remote
	echo "Adding a remote for $REMOTE..."
	git remote remove $REMOTE
	git remote add $REMOTE $REMOTE_URL || { echo "Failed to add remote!"; return 1; }

	# Fetch changes from remote
	echo "Fetching from remote $REMOTE..."
	git fetch $REMOTE

	# Check out the target branch
	echo "Checking out target branch $NEWBRANCH"
	git switch $NEWBRANCH || { echo "Failed to change branches!"; return 1; }

	# Update
	echo "Pulling latest changes from remote..."
	git merge "${REMOTE}/${NEWBRANCH}"

	# Merge any unmerged changes from master
	echo "Updating branch from $CURBRANCH..."
	git merge "${REMOTE}/${CURBRANCH}"

	if ! git diff-index --quiet HEAD --; then
	 	echo "There are uncommited changes on this repository."
		echo "Stopping automation script"
		return 1
	fi

	# Reset
	echo "Resetting to last commit..."
	git reset HEAD --hard

	[ "${DRYRUN}" == "n" ] && {
		echo "Pushing any merged changes..."
		git push $REMOTE $NEWBRANCH
	} || echo "Skipping push to Steam because this is a dry run."

	if [ $NEWBRANCH != "steam" ]; then
	echo "Copy EntropyZero2_english files..."
	cp resource/EntropyZero2_english.txt 'resource/'$NEWFOLDERNAME'_english.txt'
	fi

	# Run resolve.sh
	./resolve.sh

	echo "Done!"
	echo "Please remember to destroy the .git folder in the demo and remove all shell scripts before distributing it"
}