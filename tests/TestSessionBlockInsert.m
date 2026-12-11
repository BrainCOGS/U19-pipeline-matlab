classdef TestSessionBlockInsert < matlab.unittest.TestCase
% Tests for the rows acquisition.SessionBlock inserts from a behavioral file
% (lab.utils.session_block_rows). No database.
%
% Regression context: populate_tables reported, for testuser_1234 2026-10-23,
%   Could not insert the blocks of session testuser_1234 2026-10-23 #0:
%   Scalar structure required for this assignment.
% The session had several blocks and the last one had no trials.

    methods (Static)
        function log = behaviorLog(trialsPerBlock)
            % A behavioral file log with numel(trialsPerBlock) blocks.
            for iBlock = numel(trialsPerBlock):-1:1
                block(iBlock).trial = struct('choice', num2cell(ones(1, trialsPerBlock(iBlock))));
            end
            log = struct('session', struct(), 'block', block);
        end

        function key = sessionKey()
            key = struct('subject_fullname', 'efonseca_ef932', 'session_date', '2026-10-23', ...
                         'session_number', 0);
        end
    end

    methods (Test)
        function last_block_without_trials(testCase)
            % The reported error: several blocks, the last one empty.
            blocks = lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), ...
                TestSessionBlockInsert.behaviorLog([3 0]));

            testCase.verifyEqual([blocks.block], [1 2]);
            testCase.verifyEqual([blocks.is_bad_block], [0 1]);
        end

        function first_block_without_trials(testCase)
            % Only the empty block is bad, not the last one.
            blocks = lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), ...
                TestSessionBlockInsert.behaviorLog([0 4 2]));

            testCase.verifyEqual([blocks.is_bad_block], [1 0 0]);
        end

        function every_block_has_trials(testCase)
            [blocks, trials] = lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), ...
                TestSessionBlockInsert.behaviorLog([2 3]));

            testCase.verifyEqual([blocks.is_bad_block], [0 0]);
            testCase.verifyEqual([trials.block], [1 1 2 2 2]);
            testCase.verifyEqual([trials.trial_idx], [1 2 1 2 3]);
            testCase.verifyFalse(isfield(trials, 'is_bad_block'));
            testCase.verifyEqual(unique({trials.subject_fullname}), {'efonseca_ef932'});
        end

        function single_block_without_trials(testCase)
            % A session with no trials at all: one bad block, no trials.
            [blocks, trials] = lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), ...
                TestSessionBlockInsert.behaviorLog(0));

            testCase.verifyEqual([blocks.is_bad_block], 1);
            testCase.verifyEmpty(trials);
        end

        function single_block_with_trials(testCase)
            [blocks, trials] = lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), ...
                TestSessionBlockInsert.behaviorLog(4));

            testCase.verifyEqual([blocks.is_bad_block], 0);
            testCase.verifyEqual([trials.trial_idx], 1:4);
        end

        function block_trial_saved_as_double(testCase)
            % A block that never ran can store trial as [] (a double), not
            % an empty struct. It counts as a block without trials.
            log = TestSessionBlockInsert.behaviorLog([2 0]);
            log.block(2).trial = [];
            [blocks, trials] = lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), log);

            testCase.verifyEqual([blocks.is_bad_block], [0 1]);
            testCase.verifyEqual([trials.trial_idx], 1:2);
        end

        function no_blocks_is_a_clear_error(testCase)
            % A file whose log.block is empty has nothing to insert. It fails
            % with its own error instead of an undefined block_struct.
            log = struct('session', struct(), 'block', struct('trial', {}));

            testCase.verifyError(@() lab.utils.session_block_rows(TestSessionBlockInsert.sessionKey(), log), ...
                'acquisition:SessionBlock:NoBlocks');
        end

        function insert_skips_trials_for_test_users_and_empty_sessions(testCase)
            % Wiring in SessionBlock.m (needs a database to run).
            repo = fileparts(fileparts(mfilename('fullpath')));
            code = fileread(fullfile(repo, 'schemas', '+acquisition', 'SessionBlock.m'));
            testCase.verifySubstring(code, 'lab.utils.session_block_rows(key, log)');
            testCase.verifySubstring(code, ...
                'if ~isempty(trial_struct) && ~startsWith(key.subject_fullname, ''testuser'')');
        end
    end
end
