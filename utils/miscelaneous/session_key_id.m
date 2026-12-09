function id = session_key_id(key)
% SESSION_KEY_ID A session's key as one text, 'subject|date|number', to
% compare sessions with ismember or unique.

    id = sprintf('%s|%s|%d', key.subject_fullname, key.session_date, key.session_number);
end
