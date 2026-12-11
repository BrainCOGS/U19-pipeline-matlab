classdef TestSyncImagingMissingTiff < matlab.unittest.TestCase
% SyncImagingBehavior must say which of a TIFF split's files are missing
% before it reads any of them. No database: the files are made in a temporary
% folder, and the lines of SyncImagingBehavior.makeTuples that fetch, order
% and check the files are run with fetchn replaced.
%
% Regression context: populate_tables reported, for recording 857,
%   Failed to load input file '.../ef932_act131_09292026_mainrecording_00001_00001.tif'.
% Recording 857 was ingested with 46 TIFFs; the 7 test files of acquisitions
% 1-4 were later deleted from disk, but imaging_pipeline.TiffSplitFile still
% lists them, so getSyncInfo failed on the first one.

    properties
        Dir
    end

    methods (TestMethodSetup)
        function make_folder(testCase)
            testCase.Dir = tempname;
            mkdir(testCase.Dir);
            testCase.addTeardown(@() rmdir(testCase.Dir, 's'));
        end
    end

    methods (Static)
        function names = tiffNames(acq, file)
            names = arrayfun(@(a, f) sprintf('ef932_act131_09292026_mainrecording_%05d_%05d.tif', a, f), ...
                             acq, file, 'UniformOutput', false);
        end

        function [num, names] = recording857()
            % Acquisitions 1-4: 7 test files; acquisition 5: 39 files.
            acq   = [1, 2 2 2, 3, 4 4, 5 * ones(1, 39)];
            file  = [1, 1:3,   1, 1:2, 1:39];
            num   = [1, 100:102, 200, 300 301, 400:438];
            names = TestSyncImagingMissingTiff.tiffNames(acq, file);
        end

        function runSync(fileNumber, fileName, fov_directory)
            % Run the lines of SyncImagingBehavior.makeTuples from fetching the
            % TiffSplitFile rows up to the getSyncInfo loop.
            repo   = fileparts(fileparts(mfilename('fullpath')));
            lines  = splitlines(fileread(fullfile(repo, 'schemas', '+imaging_pipeline', 'SyncImagingBehavior.m')));
            first  = find(contains(lines, 'fetchn(imaging_pipeline.TiffSplitFile'), 1);
            last   = find(startsWith(strtrim(lines), 'for iFile = 1:numel(movieFiles)'), 1) - 1;
            body   = strjoin(lines(first:last), newline);

            fetchn = @(varargin) deal(fileNumber(:), fileName(:)); %#ok<NASGU>
            imaging_pipeline = struct('TiffSplitFile', true); %#ok<NASGU>
            key = true; %#ok<NASGU>
            evalc(body);
        end
    end

    methods
        function touch(testCase, names)
            for i = 1:numel(names)
                fclose(fopen(fullfile(testCase.Dir, names{i}), 'w'));
            end
        end

        function err = verifyMissing(testCase, fileNumber, fileName)
            err = [];
            try
                TestSyncImagingMissingTiff.runSync(fileNumber, fileName, testCase.Dir);
            catch err
            end
            testCase.assertNotEmpty(err, 'No error for missing TIFF files.');
            testCase.verifyEqual(err.identifier, 'SyncImagingBehavior:missingTiff');
        end
    end

    methods (Test)

        % ---- SyncImagingBehavior.makeTuples ----

        function deleted_test_files_are_reported_before_reading(testCase)
            % The reported case: the 7 files of acquisitions 1-4 are gone.
            [num, names] = TestSyncImagingMissingTiff.recording857();
            testCase.touch(names(8:end));
            err = testCase.verifyMissing(num, names);
            testCase.verifySubstring(err.message, '7 of 46 files');
            testCase.verifySubstring(err.message, names{1});
            testCase.verifySubstring(err.message, 'Restore them, or ask the pipeline maintainers how to re-ingest the recording.');
        end

        function all_files_present_passes(testCase)
            [num, names] = TestSyncImagingMissingTiff.recording857();
            testCase.touch(names);
            TestSyncImagingMissingTiff.runSync(num, names, testCase.Dir);
        end

        function rows_out_of_order_report_missing_in_file_order(testCase)
            [num, names] = TestSyncImagingMissingTiff.recording857();
            testCase.touch(names([1 3 5:end]));
            shuffle = numel(num):-1:1;
            err = testCase.verifyMissing(num(shuffle), names(shuffle));
            testCase.verifySubstring(err.message, '2 of 46 files');
            testCase.verifyLessThan(strfind(err.message, names{2}), strfind(err.message, names{4}));
        end

        % ---- assertTiffFilesExist ----

        function no_files_passes(testCase)
            assertTiffFilesExist({}, testCase.Dir);
        end

        function one_missing_file(testCase)
            names = TestSyncImagingMissingTiff.tiffNames([1 1], [1 2]);
            testCase.touch(names(2));
            files = fullfile(testCase.Dir, names);
            try
                assertTiffFilesExist(files, testCase.Dir);
                testCase.verifyFail('No error for a missing TIFF file.');
            catch err
                testCase.verifyEqual(err.identifier, 'SyncImagingBehavior:missingTiff');
                testCase.verifySubstring(err.message, '1 of 2 files');
                testCase.verifySubstring(err.message, names{1});
                testCase.verifyEmpty(strfind(err.message, names{2}));
                testCase.verifyEmpty(strfind(err.message, 'more'));
            end
        end

        function all_files_missing(testCase)
            names = TestSyncImagingMissingTiff.tiffNames(ones(1, 3), 1:3);
            files = fullfile(testCase.Dir, names);
            testCase.verifyError(@() assertTiffFilesExist(files, testCase.Dir), ...
                'SyncImagingBehavior:missingTiff');
        end

        function long_list_is_capped(testCase)
            names = TestSyncImagingMissingTiff.tiffNames(ones(1, 20), 1:20);
            files = fullfile(testCase.Dir, names);
            try
                assertTiffFilesExist(files, testCase.Dir);
                testCase.verifyFail('No error for missing TIFF files.');
            catch err
                testCase.verifySubstring(err.message, '20 of 20 files');
                testCase.verifySubstring(err.message, names{3});
                testCase.verifyEmpty(strfind(err.message, names{4}));
                testCase.verifySubstring(err.message, 'and 17 more');
            end
        end

        function hint_survives_slack_truncation(testCase)
            % report_populate_errors cuts each message to 400 characters; the
            % count, folder and what to do must come before the file names.
            fov = ['/mnt/cup/braininit/Data/Raw/imaging/efonseca/' ...
                   'efonseca_ef932_act131/20260929_g0/09292026'];
            [~, names] = TestSyncImagingMissingTiff.recording857();
            files = fullfile(fov, names);
            try
                assertTiffFilesExist(files, fov);
                testCase.verifyFail('No error for missing TIFF files.');
            catch err
                head = err.message(1:min(end, 397));
                testCase.verifySubstring(head, '46 of 46 files');
                testCase.verifySubstring(head, fov);
                testCase.verifySubstring(head, 'Restore them, or ask the pipeline maintainers how to re-ingest the recording.');
            end
        end
    end
end
