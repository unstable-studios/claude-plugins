# Before and after

Rewrites grouped by what was wrong. Most come from spoolbook (filament
profiles for PrusaSlicer), where the guide started.

## A sentence where the surface wants a fragment

| Before                                                    | After                                  |
| --------------------------------------------------------- | -------------------------------------- |
| Your run has been saved successfully!                     | Run saved                              |
| You don't have any filaments yet. Why not add one?        | No filaments yet · Add filament…       |
| Add a new printer…                                        | Add printer…                           |
| Your libraries                                            | Libraries                              |
| Click here to learn more about sharing                    | How sharing works                      |

## Talks to the person, or speaks as "we"

| Before                                                                                  | After                                                         |
| --------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| Oops! We're having trouble loading your runs. Please try again.                         | Couldn't load runs · Try again                                |
| Couldn't reach the server. Your changes are saved here and sync when you're back online. | Offline · Changes sync when you reconnect.                    |
| Are you sure you want to delete this library? · OK                                      | Delete “Shop”? · This can't be undone. · Delete               |
| You entered an invalid diameter.                                                        | Enter a diameter between 1.5 and 3.0 mm.                      |

## Explains the mechanism

| Before                                                                                                                                                                                | After                                                                      |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------- |
| Each preset carries its Prusa parent's full settings, taken from Prusa Research's system profiles: the ones your PrusaSlicer version installs, from the preset repository PrusaSlicer itself uses. | Presets are built on Prusa's system profiles for this PrusaSlicer version. |

## Narrates, and chains clauses

| Before                                                                                                                                                                                                | After                                                                                         |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
| Someone shared this filament's profiles with you. Download the PrusaSlicer presets below, or copy it into your own libraries to calibrate on from there; your copy is yours, and later changes here don't reach it. | Read-only · Download presets · Copy to library… *Note: the copy dialog says the copy stops updating.* |

## Justifies

| Before                                                                                                                                                | After                                                                 |
| ----------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------- |
| This test is meant to come later: do Filament diameter first. You can still record it, but its result rests on settings that aren't calibrated yet. | Do ⟨Filament diameter⟩ first. Results recorded now may be inaccurate. |

## Edge cases up front

| Before                                                                                                                                                                                                                                         | After                                                                                                                         |
| ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Anyone with a link sees this library, or one filament's profiles, as it is in the cloud now, and can download the presets… No account needed. That includes run notes and spool details; photos and data sheets only if you include them. … | Anyone with the link can view and download presets. No account needed. *Note: the rest goes behind a "What's shared" toggle.* |

## Cut too far (and fixed)

| Too short                          | Right                                                                     |
| ---------------------------------- | ------------------------------------------------------------------------- |
| You left the team that had "Shop". | You no longer have access to the team that had “Shop”. *Note: owners can remove members, so "left" may be false.* |
| Deleting can't be undone.          | Deleting can't be undone. A team library is deleted for every member.     |
| Results recorded now may be off.   | Results recorded now may be inaccurate.                                   |
