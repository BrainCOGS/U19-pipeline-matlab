function [block_struct, trial_struct] = session_block_rows(key, log)
% SESSION_BLOCK_ROWS  acquisition.SessionBlock and SessionBlockTrial rows of a behavioral file.
%
%   [block_struct, trial_struct] = lab.utils.session_block_rows(key, log)
%
%   key = acquisition.Session key (subject_fullname, session_date, session_number)
%   log = behavioral file log as stored by ViRMEn
%
%   Returns one block row per log.block, with is_bad_block = 1 for a block
%   without trials, and one trial row per trial ([] when there are none).
%   Touches no database, so it can be tested on its own.

    %A file without blocks has nothing to insert. Such sessions are normally
    %flagged is_bad_session (0 trials) by Session.
    if isempty(log.block)
        error('acquisition:SessionBlock:NoBlocks', ...
            'The behavior file of session %s %s #%d has no blocks', ...
            key.subject_fullname, key.session_date, key.session_number);
    end

    trials = {};
    for iBlock = 1:length(log.block)
        block_tuple = key;
        block_tuple.block = iBlock;

        %A block that never ran can store trial as [] instead of an empty
        %struct
        trial = log.block(iBlock).trial;
        if isstruct(trial) && isfield(trial, 'choice')
            nTrials = length([trial.choice]);
        else
            nTrials = 0;
        end
        for itrial = 1:nTrials
            trial_tuple = block_tuple;
            trial_tuple.trial_idx = itrial;
            trials{end+1} = trial_tuple; %#ok<AGROW>
        end

        %A block without trials is a bad block
        block_tuple.is_bad_block = double(nTrials == 0);
        block_struct(iBlock) = block_tuple; %#ok<AGROW>
    end
    trial_struct = [trials{:}];
end
