classdef TestSyncImagingFileOrder < matlab.unittest.TestCase
% SyncImagingBehavior must read a TIFF split's files in file_number order,
% whatever the file numbers are. No database: the lines that fetch and order
% the files are read from SyncImagingBehavior.m and run with fetchn replaced.
%
% Regression context: populate_tables reported, for recordings 857 and 891,
%   Index exceeds the number of array elements. Index must not exceed 46.
%   Index exceeds the number of array elements. Index must not exceed 32.
% U19-pipeline-python numbers the files of acquisition a > 1 from
% (a-1)*100, so file_number is not 1..N: 857 (acquisitions 1-5, 46 files)
% has 1, 100-102, 200, 300, 301, 400-438, and 891 (acquisition 23 only,
% 32 files) has 2200-2231.

    methods (Static)
        function movieFiles = orderedFiles(fileNumber, fileName)
            % Run the file-ordering lines of SyncImagingBehavior.makeTuples on
            % TiffSplitFile rows (fileNumber, fileName) in the order the
            % database returns them, and return the full paths in read order.
            repo   = fileparts(fileparts(mfilename('fullpath')));
            lines  = splitlines(fileread(fullfile(repo, 'schemas', '+imaging_pipeline', 'SyncImagingBehavior.m')));
            first  = find(contains(lines, 'fetchn(imaging_pipeline.TiffSplitFile'), 1);
            last   = find(contains(lines, 'imagingF') & contains(lines, 'struct(''movieFile'''), 1);
            body   = strjoin(lines(first:last), newline);

            fetchn = @(varargin) deal(fileNumber(:), fileName(:)); %#ok<NASGU>
            imaging_pipeline = struct('TiffSplitFile', true); %#ok<NASGU>
            key = true; %#ok<NASGU>
            fov_directory = 'fov'; %#ok<NASGU>
            eval(body);
            movieFiles = {imagingF.movieFile};
        end

        function names = tiffNames(acq, file)
            names = arrayfun(@(a, f) sprintf('ef932_act131_mainrecording_%05d_%05d.tif', a, f), ...
                             acq, file, 'UniformOutput', false);
        end

        function verifyOrder(testCase, fileNumber, names, expected)
            got = TestSyncImagingFileOrder.orderedFiles(fileNumber, names);
            testCase.verifyEqual(got, cellfun(@(x) fullfile('fov', x), expected, 'UniformOutput', false));
        end
    end

    methods (Test)
        function one_acquisition_numbered_from_one(testCase)
            names = TestSyncImagingFileOrder.tiffNames(ones(1, 5), 1:5);
            TestSyncImagingFileOrder.verifyOrder(testCase, 1:5, names, names);
        end

        function rows_returned_out_of_order(testCase)
            names = TestSyncImagingFileOrder.tiffNames(ones(1, 4), 1:4);
            shuffle = [3 1 4 2];
            TestSyncImagingFileOrder.verifyOrder(testCase, shuffle, names(shuffle), names);
        end

        function one_file(testCase)
            names = TestSyncImagingFileOrder.tiffNames(1, 1);
            TestSyncImagingFileOrder.verifyOrder(testCase, 1, names, names);
        end

        function single_late_acquisition(testCase)
            % Recording 891: acquisition 23 only, file numbers 2200-2231.
            names = TestSyncImagingFileOrder.tiffNames(23 * ones(1, 32), 1:32);
            TestSyncImagingFileOrder.verifyOrder(testCase, 2200:2231, names, names);
        end

        function several_acquisitions(testCase)
            % Recording 857: acquisitions 1-5, 46 files.
            acq  = [1, 2 2 2, 3, 4 4, 5 * ones(1, 39)];
            file = [1, 1:3,   1, 1:2, 1:39];
            num  = [1, 100:102, 200, 300 301, 400:438];
            names = TestSyncImagingFileOrder.tiffNames(acq, file);
            TestSyncImagingFileOrder.verifyOrder(testCase, num, names, names);
        end

        function several_acquisitions_out_of_order(testCase)
            acq  = [1 1 2 2];
            file = [1 2 1 2];
            num  = [1 2 100 101];
            names = TestSyncImagingFileOrder.tiffNames(acq, file);
            shuffle = [4 1 3 2];
            TestSyncImagingFileOrder.verifyOrder(testCase, num(shuffle), names(shuffle), names);
        end
    end
end
