classdef TestSpatialTimeBlobsInsert < matlab.unittest.TestCase
% Tests for behavior.SpatialTimeBlobs. No database: insertSpatialTimeBlob and
% get_spatial_time_vars_session are read from SpatialTimeBlobs.m and run on
% synthetic logs, with an insert that, like DataJoint, rejects empty values for
% the table's non-nullable blobs.
%
% Regression context: populate_tables printed, for 8 sessions (e.g. mjs20_35
% 2025-11-07, whose only block has no completed trials),
%   attribute `iteration_matrix` is not nullable.
%   'Error in here: .../datajoint-matlab/+dj/Relvar.m, Relvar.insert/makePlaceholder, 240'

    properties (Constant)
        LOG_KEY = 'TestSpatialTimeBlobsInsert_log';
        BLOBS = {'iteration_matrix', 'trial_time', 'cumulative_session_time', ...
                 'collision', 'position', 'velocity', 'sensor_dots'};
    end

    methods (TestMethodSetup)
        function resetLog(testCase)
            setappdata(0, testCase.LOG_KEY, {});
            testCase.addTeardown(@() rmappdata(0, testCase.LOG_KEY));
        end
    end

    methods (Static)
        function lines = sourceLines()
            repo  = fileparts(fileparts(mfilename('fullpath')));
            lines = splitlines(fileread(fullfile(repo, 'schemas', '+behavior', 'SpatialTimeBlobs.m')));
        end

        function spatial_time_struct = spatialVars(log)
            % Body of the static get_spatial_time_vars_session, run on log.
            lines = TestSpatialTimeBlobsInsert.sourceLines();
            first = find(contains(lines, 'function spatial_time_struct = get_spatial_time_vars_session(log)'), 1);
            last  = find(contains(lines, 'spatial_time_struct.sensor_dots '), 1);
            eval(strjoin(lines(first+1:last), newline));
        end

        function inserted = runInsert(key, log)
            % Body of insertSpatialTimeBlob, run with a recording insert.
            lines = TestSpatialTimeBlobsInsert.sourceLines();
            first = find(contains(lines, 'function insertSpatialTimeBlob('), 1);
            last  = first + find(~cellfun(@isempty, regexp(lines(first+1:end), '^ {8}end\s*$', 'once')), 1);
            body  = strjoin(lines(first+1:last-1), newline);

            self = struct('insert', @TestSpatialTimeBlobsInsert.insert); %#ok<NASGU>
            behavior = struct('SpatialTimeBlobs', struct( ...
                'get_spatial_time_vars_session', @TestSpatialTimeBlobsInsert.spatialVars)); %#ok<NASGU>
            eval(body);
            inserted = getappdata(0, TestSpatialTimeBlobsInsert.LOG_KEY);
        end

        function insert(row)
            % Like dj.Relvar/insert: empty values are NULL, which these blobs don't allow.
            for f = TestSpatialTimeBlobsInsert.BLOBS
                if isempty(row.(f{1}))
                    error('attribute `%s` is not nullable.', f{1});
                end
            end
            log = getappdata(0, TestSpatialTimeBlobsInsert.LOG_KEY);
            setappdata(0, TestSpatialTimeBlobsInsert.LOG_KEY, [log {row}]);
        end

        function trial = makeTrial(nIter, start, choice)
            trial = struct('choice', choice, 'start', start, ...
                'time', (0:nIter-1)' * 0.1, 'sensorDots', ones(nIter, 4), ...
                'position', zeros(nIter, 3), 'velocity', zeros(nIter, 3), 'collision', false(nIter, 1));
        end

        function log = behaviorLog(trialsPerBlock)
            % One block per element; block i has trialsPerBlock{i} = [iterations per trial].
            for iBlock = numel(trialsPerBlock):-1:1
                nIters = trialsPerBlock{iBlock};
                trials = TestSpatialTimeBlobsInsert.makeTrial(1, 0, 1);
                trials = trials([]);
                for j = 1:numel(nIters)
                    trials(j) = TestSpatialTimeBlobsInsert.makeTrial(nIters(j), 10 * (j - 1), 1);
                end
                block(iBlock).trial = trials;
                block(iBlock).start = [2025 11 7 10 iBlock 0];
            end
            log = struct('session', struct(), 'block', block);
        end

        function key = sessionKey()
            key = struct('subject_fullname', 'mjs20_35', 'session_date', '2025-11-07', 'session_number', 0);
        end
    end

    methods (Test)
        function no_completed_trials(testCase)
            % The reported case: the only block has no completed trials.
            log = TestSpatialTimeBlobsInsert.behaviorLog({[]});
            testCase.verifyError(@() TestSpatialTimeBlobsInsert.runInsert( ...
                TestSpatialTimeBlobsInsert.sessionKey(), log), 'behavior:SpatialTimeBlobs:NoTrials');
            testCase.verifyEmpty(getappdata(0, testCase.LOG_KEY));
        end

        function only_trial_without_choice(testCase)
            % A trial that was not completed (no choice) is not counted.
            log = TestSpatialTimeBlobsInsert.behaviorLog({5});
            log.block(1).trial(1).choice = [];
            testCase.verifyError(@() TestSpatialTimeBlobsInsert.runInsert( ...
                TestSpatialTimeBlobsInsert.sessionKey(), log), 'behavior:SpatialTimeBlobs:NoTrials');
        end

        function trials_are_stored(testCase)
            log = TestSpatialTimeBlobsInsert.behaviorLog({[3 2], 4});
            inserted = TestSpatialTimeBlobsInsert.runInsert(TestSpatialTimeBlobsInsert.sessionKey(), log);

            testCase.verifyNumElements(inserted, 1);
            row = inserted{1};
            testCase.verifyEqual(row.subject_fullname, 'mjs20_35');
            testCase.verifyEqual(row.iteration_matrix, ...
                [1 1 1; 1 1 2; 1 1 3; 1 2 1; 1 2 2; 2 1 1; 2 1 2; 2 1 3; 2 1 4]);
            testCase.verifyEqual(size(row.position), [9 3]);
            testCase.verifyEqual(numel(row.trial_time), 9);
        end

        function empty_block_next_to_trials(testCase)
            log = TestSpatialTimeBlobsInsert.behaviorLog({[], 2});
            inserted = TestSpatialTimeBlobsInsert.runInsert(TestSpatialTimeBlobsInsert.sessionKey(), log);
            testCase.verifyEqual(inserted{1}.iteration_matrix, [2 1 1; 2 1 2]);
        end

        function key_source_needs_a_good_block(testCase)
            % Sessions whose blocks are all bad (no completed trials) have nothing
            % to store, so they are not in the key source.
            code = strjoin(TestSpatialTimeBlobsInsert.sourceLines(), newline);
            keySource = regexp(code, 'keySource\s*=\s*([^;]*);', 'tokens', 'once');
            testCase.verifyNotEmpty(regexp(keySource{1}, ...
                'acquisition\.SessionBlock\s*&\s*struct\(''is_bad_block'',\s*0\)', 'once'));
        end

        function insert_errors_are_thrown(testCase)
            % makeTuples throws insert errors so populate_tables reports them.
            code = strjoin(TestSpatialTimeBlobsInsert.sourceLines(), newline);
            testCase.verifyEmpty(regexp(code, 'Error in here', 'once'));
            testCase.verifyNotEmpty(regexp(code, ...
                'self\.insertSpatialTimeBlob\([^\n]*\n\s*catch\s+err\s*\n\s*throw\(', 'once'));
        end
    end
end
