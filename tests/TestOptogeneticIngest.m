classdef TestOptogeneticIngest < matlab.unittest.TestCase
% acquisition.SessionManipulation.ingest_previous_optogenetic_sessions reads the
% behavior file of every recent session, of every task. No database: the loop
% is read from SessionManipulation.m and run with read_behavior_file and insert
% replaced.
%
% Regression context (code review of #95): a session whose file has no Towers
% log (a non-Towers task) or an empty log.block stopped the whole ingest with
%   Reference to non-existent field 'log'.
% or an index error at log.block(1), so the sessions after it were never read.

    properties (Constant)
        LOG_KEY = 'TestOptogeneticIngest_inserted';
    end

    methods (TestMethodSetup)
        function resetLog(testCase)
            setappdata(0, testCase.LOG_KEY, {});
            testCase.addTeardown(@() rmappdata(0, testCase.LOG_KEY));
        end
    end

    methods (Static)
        function inserted = runIngest(files)
            % files{i} is the data read_behavior_file returns for session i,
            % or [] when the file can't be read.
            logKey = TestOptogeneticIngest.LOG_KEY;
            repo   = fileparts(fileparts(mfilename('fullpath')));
            lines  = splitlines(fileread(fullfile(repo, 'schemas', '+acquisition', 'SessionManipulation.m')));
            first  = find(contains(lines, 'opto_sessions = 0;'), 1);
            last   = find(contains(lines, 'opto_sessions, length(prev_sessions));'), 1);
            body   = strjoin(lines(first:last), newline);

            prev_sessions = struct('session_number', num2cell(1:numel(files))); %#ok<NASGU>
            read = @(key) TestOptogeneticIngest.readFile(files, key);
            lab = struct('utils', struct('read_behavior_file', read)); %#ok<NASGU>
            self = []; %#ok<NASGU>
            insert = @(~, key, ~) setappdata(0, logKey, [getappdata(0, logKey), {key}]); %#ok<NASGU>
            evalc(body);
            inserted = getappdata(0, logKey);
        end

        function [status, data] = readFile(files, key)
            data = files{key.session_number};
            status = ~isempty(data);
        end

        function data = towersFile(isOpto)
            block = struct('trial', struct());
            if isOpto
                block.lsrepoch = 1;
            end
            data = struct('log', struct('block', block));
        end
    end

    methods (Test)
        function opto_sessions_inserted(testCase)
            files = {TestOptogeneticIngest.towersFile(true), ...
                     TestOptogeneticIngest.towersFile(false), ...
                     []};
            inserted = TestOptogeneticIngest.runIngest(files);

            testCase.verifyNumElements(inserted, 1);
            testCase.verifyEqual(inserted{1}.session_number, 1);
            testCase.verifyEqual(inserted{1}.manipulation_type, 'optogenetics');
        end

        function files_without_blocks_are_skipped(testCase)
            % A non-Towers file (no log), a log without blocks and an empty
            % log.block don't stop the sessions after them being read.
            files = {struct('other', 1), ...
                     struct('log', struct('session', struct())), ...
                     struct('log', struct('block', struct('trial', {}))), ...
                     TestOptogeneticIngest.towersFile(true)};
            inserted = TestOptogeneticIngest.runIngest(files);

            testCase.verifyNumElements(inserted, 1);
            testCase.verifyEqual(inserted{1}.session_number, 4);
        end
    end
end
