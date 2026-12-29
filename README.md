# Upload Celestia Add-ons

To build the validator locally, use Swift 6.2 or later and install GdkPixbuf with `brew install gdk-pixbuf pkgconf` on macOS or `sudo apt install libgdk-pixbuf-2.0-dev pkg-config zlib1g-dev` on Ubuntu. Then run `swift build`.

## Prepare Add-on

Check [Make an Add-on](https://celestia.mobi/make-addon) before submitting your add-on.

## Login with a GitHub Account

Go to the [Update Addon](https://celestia.mobi/submit-addon) page and login with your GitHub account.

## Fill in Information

Fill in the information about this add-on you are adding, changing, or removing.

Supported types are `addon`, `script`, and `hook`. Hooks require a nonempty `mainScriptName` (`main_script_name.txt` in ZIP submissions, or `main_script_name` in pending CloudKit records) pointing to a file relative to the root of `addon.zip`. The path must already be normalized: no `.` or `..` components, repeated `/` separators, or trailing `/`. Each folder and filename must match the case in the archive exactly. Directories and paths outside the add-on are rejected. Updates to hooks must also keep a valid main script; existing item types cannot be changed. Hooks are excluded from Steam Workshop sync.

Symbolic links are rejected in submission ZIPs and `addon.zip` for all types because they are not supported on Windows.

Scripts and hooks may provide `preserved_paths.txt` (one path per line), or a `preserved_paths` String List in pending CloudKit records. These are published as the `preservedPaths` String List on ResourceItem records and identify files or directories generated at runtime that should survive updates. Paths must be nonempty, normalized, relative to the script/hook root, and absent from `addon.zip` (including case-insensitive matches). Existing parent directories are allowed, but packaged files cannot be ancestors. Absolute paths, `.`/`..` components, components ending in a dot or space, repeated or trailing `/`, backslashes, colons, and control characters are rejected.

Omitting preserved paths on an update keeps the existing list, which is validated against replacement contents too. To clear it, include `remove_preserved_paths.txt` containing `remove`, or set the pending CloudKit boolean `remove_preserved_paths` to true. Removal is only allowed on updates and cannot be combined with a replacement list. Empty lists are rejected; use the removal flag instead.

Optional `min_version.txt` and `max_version.txt` files specify signed 64-bit integer version bounds. Pending CloudKit records use `min_version` and `max_version` INT64 fields; published ResourceItem records use `minVersion` and `maxVersion`. When both bounds are provided, `max_version` must be greater than or equal to `min_version`. These fields are supported on creation and updates. Omitting either field on an update preserves its existing value.

To remove an existing version requirement, include `remove_min_version.txt` or `remove_max_version.txt` containing `remove`, or set the corresponding pending CloudKit boolean `remove_min_version` or `remove_max_version` to true. Removal is only allowed on updates and cannot be combined with a replacement value for the same bound. In the submission page's update mode, enable the relevant Change toggle and select None to remove that requirement; leaving the toggle off preserves it.

Use `celaddon://item?item=<ID>` for add-on references and `celguide://guide?guide=<ID>` for guide references. Direct `celestia.mobi/resources/item` and `celestia.mobi/resources/guide` web links are rejected in submitted text, including descriptions, notes, image captions, and additional HTML. The website converts native links to web links when displaying them in a browser.

## Submitting Add-ons

After clicking the `Submit` button, two pop-up windows will appear. On its first pop-up, simply enter the title of the addon you submitted

![image](https://github.com/celestiamobile/celestia-addon-validator/assets/95486841/7f720084-b43d-46d1-9714-0b67e88e447c)

The second pop-up window is optional. State the changes you made on the addon's update on this window. Simply click `OK` if it is an entirely new addon submitted

![image](https://github.com/celestiamobile/celestia-addon-validator/assets/95486841/36874e29-44f9-41bc-b69f-b8c481e05437)

The page will then automatically create a PR for you once the two pop-up windows are successfully filled up.

![image](https://github.com/celestiamobile/celestia-addon-validator/assets/95486841/d2a16b23-7f8f-488d-accf-6b51479330ef)

## Error Creating Pull Request

If the pull request is not created, there might be an issue with with your fork of this repository. The root cause might be that the size of your fork of this repository is getting too large. You can reset your fork of the repository by deleting it. Before deleting it, ensure that you don't have any open pull requests.

Go to your fork of this repository in https://github.com/YOUR_GITHUB_USERNAME/celestia-addon-validator.git \(replace YOUR_GITHUB_USERNAME with your GitHub user name\) and navigate to Settings. Find "Delete this repository" down the page and follow the instructions.

## Check Validation Result

Validation should only take a few minutes.

If validation fails, it will appear like this.

![failing vaidation](images/failing-validation.png)

Click `Details`, and see where it goes wrong.

![failing vaidation details](images/validation-details.png)

In this example, `title` is missing in submitting a new add-on. If it fails, Click `Close pull request` and start from the beginning.

In a successful validation, a summary will be displayed in details.

![successful vaidation details](images/successful-validation.png)

`Related Object Paths` lists objects in the add-on, check and ensure the list is correct.

## Upload to celestia.mobi

After it passes validation, a collaborator can merge this pull request. After the pull request is merged, more checks will be performed automatically and the add-on will be uploaded to celestia.mobi.

It may take up to about an hour after the pull request is merged for users to see the changes on celestia.mobi.
