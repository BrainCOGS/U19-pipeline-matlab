%{
-> acquisition.Session
block                       : tinyint                       # block number
---
is_bad_block               : tinyint                       #check if block has              
%}

classdef SessionBlock < dj.Imported
    properties
        keySource =  acquisition.Session & struct('is_bad_session', 0);
    end
    methods(Access=protected)
        function makeTuples(self, key)
            
            [status, data] = lab.utils.read_behavior_file(key);
            if status
                %Check if it is a real behavioral file (the key source has
                %every task's sessions)
                if isfield(data, 'log') && isfield(data.log, 'session')
                    %Insert Blocks and trails from BehFile. Errors are
                    %thrown, not printed, so populate returns the failed key
                    %and populate_tables reports it to Slack.
                    try
                        self.insertSessionBlockFromFile(key, data.log)
                    catch err
                        throw(addCause(MException('acquisition:SessionBlock:InsertFailed', ...
                            'Could not insert the blocks of session %s %s #%d: %s', ...
                            key.subject_fullname, key.session_date, key.session_number, ...
                            err.message), err));
                    end
                else
                    fprintf('No Towers blocks in the behavioral file of session %s %s #%d\n', ...
                        key.subject_fullname, key.session_date, key.session_number)
                end
            else
                days_from_session = days(datetime('now') - datetime(key.session_date));
                if days_from_session > 3
                    update(acquisition.Session & key, 'is_bad_session', 1);
                end
            end
            
        end
        
    end
    
    % Public methods
    methods
        function insertSessionBlockFromFile(self, key,log)
            % Insert blocks and blocktrials record from behavioralfile
            % Called at the end of training or when populating towersBlock
            % Input
            % self = behavior.TowersBlock instance
            % key  = behavior.TowersSession key (subject_fullname, date, session_no)
            % log  = behavioral file as stored in Virmen
            
            [block_struct, trial_struct] = lab.utils.session_block_rows(key, log);

            %Single insert for all session
            self.insert(block_struct);
            if ~isempty(trial_struct) && ~startsWith(key.subject_fullname, 'testuser')
                insert(acquisition.SessionBlockTrial, trial_struct)
            end
            
        end
    end
end



