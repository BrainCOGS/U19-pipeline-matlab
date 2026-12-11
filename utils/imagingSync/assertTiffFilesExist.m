function assertTiffFilesExist(movieFiles, fov_directory)
% ASSERTTIFFFILESEXIST  Error if any of a TIFF split's files is not on disk.
%
%   assertTiffFilesExist(movieFiles, fov_directory)
%
%   movieFiles    : full paths of the files imaging_pipeline.TiffSplitFile
%                   lists for the split, in read order
%   fov_directory : the folder they should be in (for the message)
%
%   SyncImagingBehavior calls this before reading any file, so a split whose
%   files were deleted after ingestion fails with one message that counts and
%   names the missing files, instead of getSyncInfo's "Failed to load input
%   file" on the first one. The count, folder and what to do come first and
%   the file names last, because report_populate_errors cuts messages to 400
%   characters for Slack.

  MAX_NAMED = 3;

  missing = movieFiles(~cellfun(@isfile, movieFiles));
  if isempty(missing)
    return
  end

  [~, names, ext] = cellfun(@fileparts, missing, 'UniformOutput', false);
  names           = strcat(names, ext);
  listed          = strjoin(names(1:min(end, MAX_NAMED)), ', ');
  if numel(names) > MAX_NAMED
    listed        = sprintf('%s and %d more', listed, numel(names) - MAX_NAMED);
  end

  error('SyncImagingBehavior:missingTiff', ...
        ['%d of %d files listed in imaging_pipeline.TiffSplitFile are missing from %s. ' ...
         'Restore them, or ask the pipeline maintainers how to re-ingest the ' ...
         'recording. Missing: %s'], ...
        numel(missing), numel(movieFiles), fov_directory, listed);
end
