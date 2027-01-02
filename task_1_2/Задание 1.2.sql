alter table logs.etl_log add column if not exists on_date date;

create table if not exists dm.dm_account_turnover_f(
on_date date,
account_rk bigint,
credit_amount numeric(23,8),
credit_amount_rub numeric(23,8),
debet_amount numeric(23,8),
debet_amount_rub numeric(23,8)
);

create table if not exists dm.dm_account_balance_f(
on_date date,
account_rk bigint,
balance_out numeric(23,8),
balance_out_rub numeric(23,8)
);

--Витрина оборотов
create or replace procedure ds.fill_account_turnover_f(i_OnDate date)
language plpgsql as $$
declare
	v_log_id bigint;
	v_rows int;
begin
	insert into logs.etl_log(process_name,table_name,status,on_date)
	values('fill_account_turnover_f','dm.dm_account_turnover_f', 'STARTED',i_OnDate)
	returning log_id into v_log_id;

	begin
		--повторный запуск без дублей
		delete from dm.dm_account_turnover_f where on_date=i_OnDate;
	
		insert into dm.dm_account_turnover_f
		with turns as(
			--счет по кредиту
			select credit_account_rk as account_rk,credit_amount,0 as debet_amount
			from ds.ft_posting_f 
			where oper_date=i_OnDate
			union all
			--счет по дебету
			select debet_account_rk as account_rk, 0, debet_amount
			from ds.ft_posting_f 
			where oper_date=i_OnDate
		),
		sums as (
			select account_rk,sum(credit_amount)::numeric as credit_amount, sum(debet_amount)::numeric as debet_amount
			from turns
			group by account_rk
		)
		select i_OnDate,s.account_rk,s.credit_amount,s.credit_amount * coalesce(r.reduced_cource,1)::numeric as credit_amount_rub,s.debet_amount,s.debet_amount * coalesce(r.reduced_cource,1)::numeric as debet_amount_rub
		from sums s
		left join ds.md_account_d a on s.account_rk=a.account_rk and i_OnDate between a.data_actual_date and a.data_actual_end_date
		left join ds.md_exchange_rate_d r on a.currency_rk=r.currency_rk and i_OnDate between r.data_actual_date and r.data_actual_end_date;
	
		get diagnostics v_rows = ROW_COUNT;
	
		update logs.etl_log set status = 'SUCCESS',finished_at=clock_timestamp(),rows_loaded=v_rows
		where log_id=v_log_id;
		
	exception when others then
		update logs.etl_log set status = 'ERROR',finished_at=clock_timestamp(),error_message=SQLERRM
		where log_id=v_log_id;
		raise warning '%', SQLERRM;
	end;
end $$;

--заполнение остатков за 31.12.2017
delete from dm.dm_account_balance_f where on_date = date'2017-12-31';

insert into dm.dm_account_balance_f
select b.on_date, b.account_rk, b.balance_out::numeric, b.balance_out::numeric * COALESCE(r.reduced_cource, 1)::numeric
from ds.ft_balance_f b
left join ds.md_exchange_rate_d r on b.currency_rk=r.currency_rk and date '2017-12-31' between r.data_actual_date and r.data_actual_end_date
where b.on_date = date '2017-12-31';

--витрина остатков
create or replace procedure ds.fill_account_balance_f(i_OnDate date)
language plpgsql as $$
declare
	v_log_id bigint;
	v_rows int;
begin
	insert into logs.etl_log(process_name,table_name,status,on_date)
	values('fill_account_balance_f','dm.dm_account_balance_f', 'STARTED',i_OnDate)
	returning log_id into v_log_id;

	begin
		delete from dm.dm_account_balance_f where on_date=i_OnDate;
	
		insert into dm.dm_account_balance_f
		select i_OnDate,a.account_rk,
			coalesce(p.balance_out, 0) + case a.char_type when 'А' then 1 when 'П' then -1 end 
					*(coalesce(t.debet_amount,0) - coalesce(t.credit_amount,0)),
			coalesce(p.balance_out_rub, 0) + case a.char_type when 'А' then 1 when 'П' then -1 end 
					*(coalesce(t.debet_amount_rub,0) - coalesce(t.credit_amount_rub,0))	
		from ds.md_account_d a
		left join dm.dm_account_balance_f p on a.account_rk=p.account_rk and p.on_date=i_OnDate -1
		left join dm.dm_account_turnover_f t on a.account_rk=t.account_rk and t.on_date=i_OnDate
		where i_OnDate between a.data_actual_date and a.data_actual_end_date;
	
		get diagnostics v_rows = ROW_COUNT;
	
		update logs.etl_log set status = 'SUCCESS',finished_at=clock_timestamp(),rows_loaded=v_rows
		where log_id=v_log_id;
		
	exception when others then
		update logs.etl_log set status = 'ERROR',finished_at=clock_timestamp(),error_message=SQLERRM
		where log_id=v_log_id;
		raise warning '%', SQLERRM;
	end;
end $$;

--Расчет за январь 2018
do $$
declare
    d date;
begin
    for d in select generate_series(DATE '2018-01-01', DATE '2018-01-31', INTERVAL '1 day')::date
    loop
        call ds.fill_account_turnover_f(d);
        call ds.fill_account_balance_f(d);
    end loop;
end $$;

select * from dm.dm_account_turnover_f;
select * from dm.dm_account_balance_f;
select * from logs.etl_log