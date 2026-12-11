classdef TestSessionBlockInsert < matlab.unittest.TestCase
% Tests for acquisition.SessionBlock.insertSessionBlockFromFile. No database:
% the method body is read from SessionBlock.m and run with the inserts
% replaced by recorders.
%
% Regression context: populate_tables reported, for testuser_1234 2026-10-23,
%   Could not insert the blocks of session testuser_1234 2026-10-23 #0:
%   Scalar structure required for this assignment.
% The session had several blocks and the last one had no trials.

    properties (Constant)
        LOG_KEY = 'TestSessionBlockInsert_log';
    end

    methods (TestMethodSetup)
        function resetLog(testCase)
            setappdata(0, testCase.LOG_KEY, struct('blocks', {{}}, 'trials', {{}}));
            testCase.addTeardown(@() rmappdata(0, testCase.LOG_KEY));
        end
    end

    methods (Static)
        function log = behaviorLog(trialsPerBlock)
            % A behavioral file log with numel(trialsPerBlock) blocks.
            for iBlock = numel(trialsPerBlock):-1:1
                trial = struct('choice', num2cell(ones(1, trialsPerBlock(iBlock))));
                if isempty(trial)
                    trial = struct('choice', {});
                end
                block(iBlock).trial = trial;
            end
            log = struct('session', struct(), 'block', block);
        end

        function key = sessionKey(subject)
            key = struct('subject_fullname', subject, 'session_date', '2026-10-23', ...
                         'session_number', 0);
        end

        function inserted = runInsert(key, log)
            % Run the body of insertSessionBlockFromFile and return what it
            % inserted into SessionBlock (blocks) and SessionBlockTrial (trials).
            logKey = TestSessionBlockInsert.LOG_KEY;
            repo   = fileparts(fileparts(mfilename('fullpath')));
            lines  = splitlines(fileread(fullfile(repo, 'schemas', '+acquisition', 'SessionBlock.m')));
            first  = find(contains(lines, 'function insertSessionBlockFromFile('), 1);
            last   = first + find(~cellfun(@isempty, regexp(lines(first+1:end), '^ {8}end\s*$', 'once')), 1);
            body   = strjoin(lines(first+1:last-1), newline);

            record = @(field, rows) setappdata(0, logKey, ...
                TestSessionBlockInsert.append(getappdata(0, logKey), field, rows));
            self   = struct('insert', @(rows) record('blocks', rows)); %#ok<NASGU>
            acquisition = struct('SessionBlockTrial', 'SessionBlockTrial'); %#ok<NASGU>
            insert = @(~, rows) record('trials', rows); %#ok<NASGU>
            eval(body);
            inserted = getappdata(0, logKey);
        end

        function log = append(log, field, rows)
            log.(field){end+1} = rows;
        end
    end

    methods (Test)
        function last_block_without_trials(testCase)
            % The reported error: several blocks, the last one empty.
            key = TestSessionBlockInsert.sessionKey('testuser_1234');
            inserted = TestSessionBlockInsert.runInsert(key, TestSessionBlockInsert.behaviorLog([3 0]));

            testCase.verifyNumElements(inserted.blocks, 1);
            testCase.verifyEqual([inserted.blocks{1}.block], [1 2]);
            testCase.verifyEqual([inserted.blocks{1}.is_bad_block], [0 1]);
        end

        function first_block_without_trials(testCase)
            % Only the empty block is bad, not the last one.
            key = TestSessionBlockInsert.sessionKey('testuser_1234');
            inserted = TestSessionBlockInsert.runInsert(key, TestSessionBlockInsert.behaviorLog([0 4 2]));

            testCase.verifyEqual([inserted.blocks{1}.is_bad_block], [1 0 0]);
        end

        function every_block_has_trials(testCase)
            key = TestSessionBlockInsert.sessionKey('efonseca_ef932');
            inserted = TestSessionBlockInsert.runInsert(key, TestSessionBlockInsert.behaviorLog([2 3]));

            testCase.verifyEqual([inserted.blocks{1}.is_bad_block], [0 0]);
            testCase.verifyNumElements(inserted.trials, 1);
            trials = inserted.trials{1};
            testCase.verifyEqual([trials.block], [1 1 2 2 2]);
            testCase.verifyEqual([trials.trial_idx], [1 2 1 2 3]);
            testCase.verifyFalse(isfield(trials, 'is_bad_block'));
            testCase.verifyEqual(unique({trials.subject_fullname}), {'efonseca_ef932'});
        end

        function single_block_without_trials(testCase)
            % A real subject's session with no trials at all: the block is
            % inserted as bad and there are no trials to insert.
            key = TestSessionBlockInsert.sessionKey('efonseca_ef932');
            inserted = TestSessionBlockInsert.runInsert(key, TestSessionBlockInsert.behaviorLog(0));

            testCase.verifyEqual([inserted.blocks{1}.is_bad_block], 1);
            testCase.verifyEmpty(inserted.trials);
        end

        function single_block_with_trials(testCase)
            key = TestSessionBlockInsert.sessionKey('efonseca_ef932');
            inserted = TestSessionBlockInsert.runInsert(key, TestSessionBlockInsert.behaviorLog(4));

            testCase.verifyEqual([inserted.blocks{1}.is_bad_block], 0);
            testCase.verifyEqual([inserted.trials{1}.trial_idx], 1:4);
        end

        function no_blocks_is_a_clear_error(testCase)
            % A file whose log.block is empty has nothing to insert. It
            % fails with its own error instead of an undefined block_struct.
            key = TestSessionBlockInsert.sessionKey('efonseca_ef932');
            log = struct('session', struct(), 'block', struct('trial', {}));

            testCase.verifyError(@() TestSessionBlockInsert.runInsert(key, log), ...
                'acquisition:SessionBlock:NoBlocks');
            inserted = getappdata(0, TestSessionBlockInsert.LOG_KEY);
            testCase.verifyEmpty(inserted.blocks);
            testCase.verifyEmpty(inserted.trials);
        end

        function block_trial_saved_as_double(testCase)
            % A block that never ran can store trial as [] (a double), not
            % an empty struct. It counts as a block without trials.
            key = TestSessionBlockInsert.sessionKey('efonseca_ef932');
            log = TestSessionBlockInsert.behaviorLog([2 0]);
            log.block(2).trial = [];
            inserted = TestSessionBlockInsert.runInsert(key, log);

            testCase.verifyEqual([inserted.blocks{1}.is_bad_block], [0 1]);
            testCase.verifyEqual([inserted.trials{1}.trial_idx], 1:2);
        end

        function test_users_get_no_trials(testCase)
            key = TestSessionBlockInsert.sessionKey('testuser_1234');
            inserted = TestSessionBlockInsert.runInsert(key, TestSessionBlockInsert.behaviorLog([2 3]));

            testCase.verifyEqual([inserted.blocks{1}.block], [1 2]);
            testCase.verifyEmpty(inserted.trials);
        end
    end
end
