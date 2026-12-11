function protocol = session_protocol(log)
% SESSION_PROTOCOL  acquisition.Session session_protocol of a behavioral file.
%
%   protocol = lab.utils.session_protocol(log)
%
%   '<log.version.code>.m <log.version.name>.mat <log.animal.protocol>'. Some
%   files store version.name as a function handle instead of a char, so every
%   part goes through lab.utils.log_value_text. Not all files have
%   log.animal.protocol; it is '' then.

    if isstruct(log.animal) && isfield(log.animal, 'protocol')
        animal_protocol = lab.utils.log_value_text(log.animal.protocol);
    else
        animal_protocol = '';
    end

    protocol = [lab.utils.log_value_text(log.version.code) '.m ' ...
        lab.utils.log_value_text(log.version.name) '.mat ' animal_protocol];
end
