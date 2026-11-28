document.querySelector('#open-center').addEventListener('click', async () => {
  const status = document.querySelector('#status');
  try {
    const result = await chrome.runtime.sendMessage('openAlarmCenter');
    status.textContent = result?.connected
      ? '스케줄러의 알림 센터를 열었어요.'
      : '스케줄러를 실행한 뒤 다시 눌러주세요.';
  } catch {
    status.textContent = '스케줄러를 실행한 뒤 다시 눌러주세요.';
  }
});
