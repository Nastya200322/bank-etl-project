from airflow import DAG
try:
    from airflow.providers.standard.operators.bash import BashOperator
except ImportError:
    from airflow.operators.bash import BashOperator

with DAG("load_ds", schedule=None, catchup=False) as dag:
    BashOperator(
        task_id="run_talend",
        bash_command=(
            "bash /opt/airflow/talend/load_ds/load_ds_run.sh "
            "--context_param db_host=host.docker.internal "
            "--context_param data_dir=/opt/airflow/data "
        ),
    )